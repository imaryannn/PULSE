// Native Apple event round trips against this process. No player or Automation
// consent is needed. Compile with PlayerEvents.swift and Artwork.swift.
import AppKit
import ImageIO
import UniformTypeIdentifiers

typealias Descriptor = NSAppleEventDescriptor
let code = PlayerEvents.code

func coverData(red: CGFloat, green: CGFloat, blue: CGFloat) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
                            bytesPerRow: 128, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
    let result = NSMutableData()
    let destination = CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
    return result as Data
}

final class PlayerFixture: NSObject {
    let cover = coverData(red: 0.25, green: 0.10, blue: 0.8)
    var source: LocalPlayer = .spotify
    var commands = [UInt32]()

    @objc func get(_ event: Descriptor, reply: Descriptor) {
        guard let spec = event.paramDescriptor(forKeyword: code("----")),
              let key = spec.forKeyword(code("seld"))?.typeCodeValue else { fatalError("Missing property specifier") }
        let container = spec.forKeyword(code("from"))
        let value: Descriptor
        switch key {
        case code("pPlS"): value = Descriptor(enumCode: code("kPSP"))
        case code("pnam"): value = Descriptor(string: "Night Signal")
        case code("pArt"): value = Descriptor(string: "The Meridian Ensemble")
        case code("pPIS"), code("ID  "): value = Descriptor(string: "track-1")
        case code("pDur"): value = Descriptor(int32: source == .spotify ? 168000 : 168)
        case code("pPos"): value = Descriptor(double: 33.25)
        case code("aUrl"): value = Descriptor(string: "https://example.invalid/cover")
        case code("pRaw"):
            precondition(container?.forKeyword(code("want"))?.typeCodeValue == code("cArt"))
            precondition(container?.forKeyword(code("seld"))?.int32Value == 1)
            value = Descriptor(descriptorType: code("tdta"), data: cover)!
        default: fatalError("Unknown property")
        }
        if ["pnam", "pArt", "pPIS", "ID  ", "pDur", "aUrl"].map(code).contains(key) {
            precondition(container?.forKeyword(code("seld"))?.typeCodeValue == code("pTrk"))
        }
        reply.setParam(value, forKeyword: code("----"))
    }

    @objc func control(_ event: Descriptor, reply: Descriptor) {
        precondition(event.eventClass == code(source.suite))
        commands.append(event.eventID)
    }
}

_ = NSApplication.shared
let fixture = PlayerFixture()
let manager = NSAppleEventManager.shared()
manager.setEventHandler(fixture, andSelector: #selector(PlayerFixture.get(_:reply:)),
                        forEventClass: code("core"), andEventID: code("getd"))
for source in LocalPlayer.allCases {
    for action in [TransportAction.previous, .toggle, .next] {
        manager.setEventHandler(fixture, andSelector: #selector(PlayerFixture.control(_:reply:)),
                                forEventClass: code(source.suite), andEventID: code(action.rawValue))
    }
}

func checkArtwork() {
    let chromatic = AlbumArtwork(data: fixture.cover)!
    let gray = AlbumArtwork(data: coverData(red: 0.2, green: 0.2, blue: 0.2))!
    precondition(chromatic.image.width == 32 && chromatic.palette.count == 2 && gray.palette.count == 2)
    precondition(AlbumArtwork(data: Data("bad image".utf8)) == nil)
    let hues = chromatic.palette.map { colour -> CGFloat in
        var hue: CGFloat = 0
        colour.usingColorSpace(.sRGB)!.getHue(&hue, saturation: nil, brightness: nil, alpha: nil)
        return hue
    }
    precondition(abs(abs(hues[0] - hues[1]) - 0.5) < 0.08)
}

checkArtwork()
DispatchQueue.global().async {
    do {
        for source in LocalPlayer.allCases {
            DispatchQueue.main.sync { fixture.source = source; fixture.commands.removeAll() }
            let target = PlayerEvents(source: source, pid: getpid())
            let state = try target.state()
            precondition(state == code("kPSP"))
            let track = try target.read(playing: true, previous: nil)!
            precondition(track.title == "Night Signal" && track.artist == "The Meridian Ensemble")
            precondition(track.duration == 168 && track.position == 33.25)
            precondition(track.elapsed(at: track.sampledAt + 5) == 38.25)
            precondition(track.elapsed(at: track.sampledAt + 200) == 168)
            let paused = try target.read(playing: false, previous: track)!
            precondition(paused.elapsed(at: paused.sampledAt + 10) == 33.25)
            switch (source, try target.cover()) {
            case let (.spotify, .remote(url)): precondition(url.absoluteString == "https://example.invalid/cover")
            case let (.music, .embedded(data)): precondition(AlbumArtwork(data: data) != nil)
            default: fatalError("Unexpected artwork type")
            }
            for action in [TransportAction.previous, .toggle, .next] { try target.perform(action) }
            DispatchQueue.main.sync { precondition(fixture.commands == ["Prev", "PlPs", "Next"].map(code)) }
        }
        print("PASS Music and Spotify event round trips, transport, progress, artwork and palette")
        exit(0)
    } catch {
        fputs("Native player test failed: \(error)\n", stderr)
        exit(1)
    }
}

// AppKit dispatches the fixture's Apple events on this thread.
let deadline = Date().addingTimeInterval(10)
while Date() < deadline {
    if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) {
        NSApp.sendEvent(event)
    }
}
fatalError("Timed out waiting for the local Apple event reply")
