import CoreMIDI
import Foundation
import PianoManCore

public struct MIDIDevice: Identifiable, Hashable, Sendable {
    public let id: Int32
    public let name: String
    public let manufacturer: String?
    public let model: String?

    public init(
        id: Int32,
        name: String,
        manufacturer: String? = nil,
        model: String? = nil
    ) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.model = model
    }

    public var instrument: PianoInstrument {
        PianoInstrument(
            uniqueID: Int(id),
            displayName: name,
            manufacturer: manufacturer,
            model: model
        )
    }
}

/// Per-source state so each connected device keeps its own MIDI running-status
/// parser and can be attributed to the right piano in practice statistics.
private final class MIDISourceContext {
    let instrument: PianoInstrument
    var parser = MIDIByteParser()

    init(instrument: PianoInstrument) {
        self.instrument = instrument
    }
}

/// Thin CoreMIDI wrapper: listens to every connected MIDI source (the Casio's
/// USB-MIDI port), reports device changes, and can send note messages to every
/// connected destination (so demos and simulator keys sound on the piano).
public final class MIDIService: @unchecked Sendable {
    private let lock = NSLock()

    private var eventHandler: (@Sendable (NoteInputEvent) -> Void)?
    private var devicesHandler: (@Sendable ([MIDIDevice], [MIDIDevice]) -> Void)?
    private var parser = MIDIByteParser()

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var outputPort = MIDIPortRef()
    private var connectedSources: Set<MIDIEndpointRef> = []
    private var sourceContexts: [MIDIEndpointRef: Unmanaged<MIDISourceContext>] = [:]
    private var destinationEndpoints: [MIDIEndpointRef] = []
    private var running = false

    public init() {}

    deinit {
        stop()
    }

    public func setEventHandler(_ handler: (@Sendable (NoteInputEvent) -> Void)?) {
        lock.lock()
        eventHandler = handler
        lock.unlock()
    }

    public func setDevicesHandler(_ handler: (@Sendable ([MIDIDevice], [MIDIDevice]) -> Void)?) {
        lock.lock()
        devicesHandler = handler
        lock.unlock()
    }

    @discardableResult
    public func start() -> Bool {
        let refCon = Unmanaged.passUnretained(self).toOpaque()

        var status = MIDIClientCreate("Piano Man" as CFString, midiNotifyProc, refCon, &client)
        guard status == noErr else { return false }

        status = MIDIInputPortCreate(client, "Piano Man Input" as CFString, midiReadProc, refCon, &inputPort)
        guard status == noErr else {
            MIDIClientDispose(client)
            client = 0
            return false
        }

        status = MIDIOutputPortCreate(client, "Piano Man Output" as CFString, &outputPort)
        guard status == noErr else {
            MIDIPortDispose(inputPort)
            inputPort = 0
            MIDIClientDispose(client)
            client = 0
            return false
        }

        lock.lock()
        running = true
        lock.unlock()

        refreshDevices()
        return true
    }

    public func stop() {
        lock.lock()
        let active = running
        running = false
        let contexts = Array(sourceContexts.values)
        sourceContexts.removeAll()
        lock.unlock()
        guard active else { return }

        if inputPort != 0 {
            MIDIPortDispose(inputPort)
            inputPort = 0
        }
        if outputPort != 0 {
            MIDIPortDispose(outputPort)
            outputPort = 0
        }
        if client != 0 {
            MIDIClientDispose(client)
            client = 0
        }
        for context in contexts {
            context.release()
        }

        lock.lock()
        connectedSources.removeAll()
        destinationEndpoints.removeAll()
        lock.unlock()
    }

    /// Re-scan sources/destinations, connect any new sources and notify the
    /// devices handler. Safe to call from any thread.
    public func refreshDevices() {
        lock.lock()
        let isRunning = running
        let input = inputPort
        lock.unlock()
        guard isRunning, input != 0 else { return }

        // Input sources
        var sources: [MIDIDevice] = []
        var presentSources: Set<MIDIEndpointRef> = []
        let sourceCount = MIDIGetNumberOfSources()
        for index in 0..<sourceCount {
            let endpoint = MIDIGetSource(index)
            guard endpoint != 0 else { continue }
            presentSources.insert(endpoint)
            let device = deviceInfo(for: endpoint)
            sources.append(device)

            lock.lock()
            let alreadyConnected = connectedSources.contains(endpoint)
            lock.unlock()
            guard !alreadyConnected else { continue }

            let context = MIDISourceContext(instrument: device.instrument)
            let retained = Unmanaged.passRetained(context)
            if MIDIPortConnectSource(input, endpoint, retained.toOpaque()) == noErr {
                lock.lock()
                connectedSources.insert(endpoint)
                sourceContexts[endpoint] = retained
                lock.unlock()
            } else {
                retained.release()
            }
        }

        lock.lock()
        let removedEndpoints = sourceContexts.keys.filter { !presentSources.contains($0) }
        var removedContexts: [Unmanaged<MIDISourceContext>] = []
        for endpoint in removedEndpoints {
            if let context = sourceContexts.removeValue(forKey: endpoint) {
                removedContexts.append(context)
            }
        }
        connectedSources.formIntersection(presentSources)
        lock.unlock()
        for endpoint in removedEndpoints {
            MIDIPortDisconnectSource(input, endpoint)
        }
        for context in removedContexts {
            context.release()
        }

        // Output destinations
        var destinations: [MIDIDevice] = []
        var endpoints: [MIDIEndpointRef] = []
        let destinationCount = MIDIGetNumberOfDestinations()
        for index in 0..<destinationCount {
            let endpoint = MIDIGetDestination(index)
            guard endpoint != 0 else { continue }
            endpoints.append(endpoint)
            destinations.append(deviceInfo(for: endpoint))
        }

        lock.lock()
        destinationEndpoints = endpoints
        let handler = devicesHandler
        lock.unlock()

        handler?(sources, destinations)
    }

    public func sendNoteOn(midiNote: Int, velocity: Int = 96, channel: Int = 0) {
        guard (0...127).contains(midiNote), (1...127).contains(velocity) else { return }
        send([UInt8(0x90 | (channel & 0x0F)), UInt8(midiNote), UInt8(velocity)])
    }

    public func sendNoteOff(midiNote: Int, channel: Int = 0) {
        guard (0...127).contains(midiNote) else { return }
        send([UInt8(0x80 | (channel & 0x0F)), UInt8(midiNote), 0])
    }

    private func send(_ bytes: [UInt8]) {
        lock.lock()
        let isRunning = running
        let output = outputPort
        let endpoints = destinationEndpoints
        lock.unlock()
        guard isRunning, output != 0, !endpoints.isEmpty else { return }

        var packetList = MIDIPacketList()
        let packet = MIDIPacketListInit(&packetList)
        guard MIDIPacketListAdd(
            &packetList,
            MemoryLayout<MIDIPacketList>.size,
            packet,
            0,
            bytes.count,
            bytes
        ) != nil else { return }

        for endpoint in endpoints {
            MIDISend(output, endpoint, &packetList)
        }
    }

    private func stringProperty(_ endpoint: MIDIEndpointRef, _ property: CFString) -> String? {
        var valueRef: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(endpoint, property, &valueRef) == noErr,
              let valueRef else { return nil }
        let raw = valueRef.takeRetainedValue() as String
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func deviceInfo(for endpoint: MIDIEndpointRef) -> MIDIDevice {
        let name = stringProperty(endpoint, kMIDIPropertyDisplayName)
            ?? stringProperty(endpoint, kMIDIPropertyName)
            ?? "MIDI Device"
        let manufacturer = stringProperty(endpoint, kMIDIPropertyManufacturer)
        let model = stringProperty(endpoint, kMIDIPropertyModel)

        var uniqueID: Int32 = 0
        if MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &uniqueID) != noErr {
            uniqueID = Int32(bitPattern: endpoint)
        }
        return MIDIDevice(
            id: uniqueID,
            name: name,
            manufacturer: manufacturer,
            model: model
        )
    }

    fileprivate func handleBytes(_ bytes: [UInt8], context: MIDISourceContext?) {
        lock.lock()
        let messages: [MIDINoteMessage]
        if let context {
            messages = context.parser.feed(bytes)
        } else {
            messages = parser.feed(bytes)
        }
        let handler = eventHandler
        let instrument = context?.instrument
        lock.unlock()
        guard let handler, !messages.isEmpty else { return }

        let now = Date().timeIntervalSinceReferenceDate
        for message in messages {
            let kind: NoteInputEvent.Kind = message.kind == .noteOn ? .noteOn : .noteOff
            handler(
                NoteInputEvent(
                    kind: kind,
                    midiNote: message.note,
                    velocity: message.velocity,
                    channel: message.channel,
                    source: .midi,
                    timestamp: now,
                    instrument: instrument
                )
            )
        }
    }

    fileprivate func handleSetupChanged() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.refreshDevices()
        }
    }
}

// MARK: - CoreMIDI C callbacks

private func midiReadProc(
    _ packetList: UnsafePointer<MIDIPacketList>,
    _ readProcRefCon: UnsafeMutableRawPointer?,
    _ srcConnRefCon: UnsafeMutableRawPointer?
) {
    guard let readProcRefCon else { return }
    let service = Unmanaged<MIDIService>.fromOpaque(readProcRefCon).takeUnretainedValue()

    var list = packetList.pointee
    let packetCount = Int(list.numPackets)

    withUnsafePointer(to: &list.packet) { start in
        var packet = start
        for _ in 0..<packetCount {
            let length = Int(packet.pointee.length)
            let bytes = withUnsafeBytes(of: packet.pointee.data) { raw in
                Array(raw.prefix(length))
            }
            if let srcConnRefCon {
                let context = Unmanaged<MIDISourceContext>.fromOpaque(srcConnRefCon).takeUnretainedValue()
                service.handleBytes(bytes, context: context)
            } else {
                service.handleBytes(bytes, context: nil)
            }
            packet = UnsafePointer(MIDIPacketNext(packet))
        }
    }
}

private func midiNotifyProc(
    _ notification: UnsafePointer<MIDINotification>,
    _ notifyRefCon: UnsafeMutableRawPointer?
) {
    guard let notifyRefCon else { return }
    let service = Unmanaged<MIDIService>.fromOpaque(notifyRefCon).takeUnretainedValue()
    service.handleSetupChanged()
}
