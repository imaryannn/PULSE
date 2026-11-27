import AppKit

enum LocalPlayer: String, CaseIterable {
    case spotify = "com.spotify.client"
    case music = "com.apple.Music"

    var name: String { self == .spotify ? "Spotify" : "Apple Music" }
    var suite: String { self == .spotify ? "spfy" : "hook" }
}

enum TransportAction: String {
    case previous = "Prev"
    case toggle = "PlPs"
    case next = "Next"
}

struct PlayingTrack {
    let source: LocalPlayer
    let id: String
    let title: String
    let artist: String
    let duration: Double
    let position: Double
    let isPlaying: Bool
    let sampledAt: TimeInterval

    func elapsed(at time: TimeInterval) -> Double {
        let elapsed = position + (isPlaying ? max(0, time - sampledAt) : 0)
        return duration > 0 ? min(duration, elapsed) : elapsed
    }
}

// Codes come from Music.sdef and Spotify.sdef. Address the running PID so a
// race with a player quitting can never relaunch it in the user's workspace.
struct PlayerEvents {
    typealias Descriptor = NSAppleEventDescriptor
    let source: LocalPlayer
    let pid: pid_t

    static func code(_ string: String) -> UInt32 {
        precondition(string.utf8.count == 4)
        return string.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func object(_ kind: String, form: String, key: Descriptor, inside: Descriptor?) throws -> Descriptor {
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: Self.code(kind)), forKeyword: Self.code("want"))
        record.setDescriptor(Descriptor(enumCode: Self.code(form)), forKeyword: Self.code("form"))
        record.setDescriptor(key, forKeyword: Self.code("seld"))
        record.setDescriptor(inside ?? .null(), forKeyword: Self.code("from"))
        guard let result = record.coerce(toDescriptorType: Self.code("obj ")) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: -1700)
        }
        return result
    }

    private func property(_ key: String, inside: Descriptor? = nil) throws -> Descriptor {
        try object("prop", form: "prop", key: Descriptor(typeCode: Self.code(key)), inside: inside)
    }

    @discardableResult
    private func send(_ suite: String, _ command: String, direct: Descriptor? = nil) throws -> Descriptor? {
        let event = Descriptor(eventClass: Self.code(suite), eventID: Self.code(command),
                               targetDescriptor: Descriptor(processIdentifier: pid), returnID: -1, transactionID: 0)
        if let direct { event.setParam(direct, forKeyword: Self.code("----")) }
        let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1.5)
        if let error = reply.paramDescriptor(forKeyword: Self.code("errn")), error.int32Value != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(error.int32Value))
        }
        return reply.paramDescriptor(forKeyword: Self.code("----"))
    }

    private func get(_ key: String, inside: Descriptor? = nil) throws -> Descriptor? {
        try send("core", "getd", direct: property(key, inside: inside))
    }

    func state() throws -> UInt32 {
        try get("pPlS")?.enumCodeValue ?? 0
    }

    func read(playing: Bool, previous: PlayingTrack?) throws -> PlayingTrack? {
        let track = try property("pTrk")
        let title = try get("pnam", inside: track)?.stringValue ?? ""
        guard !title.isEmpty else { return nil }
        let artist = (try? get("pArt", inside: track)?.stringValue) ?? ""
        let nativeID = (try? get(source == .spotify ? "ID  " : "pPIS", inside: track)?.stringValue) ?? ""
        let id = [source.rawValue, nativeID, title, artist].joined(separator: "\u{1F}")
        let duration: Double
        if previous?.id == id, let known = previous?.duration, known > 0 {
            duration = known
        } else {
            let raw = (try? get("pDur", inside: track)?.doubleValue) ?? 0
            // Spotify's player returns milliseconds, Music returns seconds.
            duration = raw.isFinite ? max(0, raw / (source == .spotify ? 1000 : 1)) : 0
        }
        let now = ProcessInfo.processInfo.systemUptime
        let rawPosition = (try? get("pPos")?.doubleValue) ?? (previous?.id == id ? previous?.elapsed(at: now) : 0) ?? 0
        return PlayingTrack(source: source, id: id, title: title, artist: artist, duration: duration,
                            position: rawPosition.isFinite ? max(0, rawPosition) : 0,
                            isPlaying: playing, sampledAt: now)
    }

    func embeddedLyrics(for expected: PlayingTrack) throws -> String? {
        guard source == .music, try read(playing: true, previous: expected)?.id == expected.id else { return nil }
        let text = try get("pLyr", inside: property("pTrk"))?.stringValue
        guard try read(playing: true, previous: expected)?.id == expected.id else { return nil }
        return text
    }

    func cover() throws -> PlayerCover? {
        let track = try property("pTrk")
        if source == .spotify {
            guard let text = try get("aUrl", inside: track)?.stringValue,
                  let url = URL(string: text), url.scheme == "https" else { return nil }
            return .remote(url)
        }
        let artwork = try object("cArt", form: "indx", key: Descriptor(int32: 1), inside: track)
        guard let data = try get("pRaw", inside: artwork)?.data, !data.isEmpty else { return nil }
        return .embedded(data)
    }

    func perform(_ action: TransportAction) throws {
        try send(source.suite, action.rawValue)
    }
}

enum PlayerCover {
    case embedded(Data)
    case remote(URL)
}
