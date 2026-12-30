import CoreMIDI
import Foundation
import PianoManCore

public struct MIDIDevice: Identifiable, Hashable, Sendable {
    public let id: Int32
    public let name: String

    public init(id: Int32, name: String) {
        self.id = id
        self.name = name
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
            sources.append(deviceInfo(for: endpoint))

            lock.lock()
            let alreadyConnected = connectedSources.contains(endpoint)
            lock.unlock()
            guard !alreadyConnected else { continue }

            if MIDIPortConnectSource(input, endpoint, nil) == noErr {
                lock.lock()
                connectedSources.insert(endpoint)
                lock.unlock()
            }
        }

        lock.lock()
        connectedSources.formIntersection(presentSources)
        lock.unlock()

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

    private func deviceInfo(for endpoint: MIDIEndpointRef) -> MIDIDevice {
        var name = "MIDI Device"
        var nameRef: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &nameRef) == noErr,
           let nameRef {
            name = nameRef.takeRetainedValue() as String
        }

        var uniqueID: Int32 = 0
        if MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &uniqueID) != noErr {
            uniqueID = Int32(bitPattern: endpoint)
        }
        return MIDIDevice(id: uniqueID, name: name)
    }

    fileprivate func handleBytes(_ bytes: [UInt8]) {
        lock.lock()
        let messages = parser.feed(bytes)
        let handler = eventHandler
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
                    timestamp: now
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
            service.handleBytes(bytes)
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
