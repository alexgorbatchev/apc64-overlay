import AppKit
import APC64Kit
import Foundation
import OverlayCore
import SwiftUI

struct CLI {
    static func run(_ arguments: [String]) {
        guard !arguments.isEmpty else {
            printUsage()
            exit(2)
        }
        if arguments[0] == "-h" || arguments[0] == "--help" || arguments[0] == "help" {
            printUsage()
            exit(0)
        }
        if arguments[0] == "--version" || arguments[0] == "version" {
            print("padcoach \(AppVersion.current)")
            exit(0)
        }
        let path = RuntimePaths.directory().appendingPathComponent("control.sock").path
        guard FileManager.default.fileExists(atPath: path) else {
            fputs("error: overlay is not running\n", stderr)
            exit(2)
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        path.withCString { p in
            withUnsafeMutableBytes(of: &address.sun_path) {
                $0.copyBytes(from: UnsafeRawBufferPointer(start: p, count: min(path.pathCount(p), $0.count)))
            }
        }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            fputs("error: cannot connect to overlay\n", stderr)
            exit(2)
        }

        let encodedArgs = (try? JSONSerialization.data(withJSONObject: arguments))
            .flatMap { String(data: $0, encoding: .utf8) }
            ?? arguments.joined(separator: " ")
        let payload = Array((encodedArgs + "\n").utf8)
        var sent = 0
        while sent < payload.count {
            let written = payload.withUnsafeBytes { raw -> Int in
                write(fd, raw.baseAddress!.advanced(by: sent), payload.count - sent)
            }
            if written <= 0 { break }
            sent += written
        }

        let isStreaming = arguments.first == "watch"
        if isStreaming {
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(fd, &chunk, chunk.count)
                if count <= 0 { break }
                let str = String(decoding: chunk[..<count], as: UTF8.self)
                fputs(str, stdout)
                fflush(stdout)
            }
            close(fd)
            return
        }

        var responseBytes: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &chunk, chunk.count)
            if count <= 0 { break }
            responseBytes.append(contentsOf: chunk[..<count])
        }
        close(fd)

        let response = String(decoding: responseBytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        print(response)
        if response.hasPrefix("error:") {
            exit(2)
        }
    }

    static func printUsage() {
        print("""
        usage: padcoach [--passive]
               padcoach <command> [args...]
               padcoach --version

        Devices (one at a time; control IDs, colours and device commands follow the active one):
          device                                 List devices, connection and the active one
          device <apc64|launchpad>               Switch the HUD and commands to a device (saved)

        HUD, Sequences & State:
          show <ctrl...> [--hold <c>] [--color <c>] [--oled <t>] [--text <t>] [--expect <t>]
          seq start [title] [--auto-advance]     Start a new incremental sequence
          seq add <ctrl...> [step flags...]      Append a step (existing steps stay intact on error)
          seq replace <1..N> <ctrl...> [flags]   Replace step N in place
          seq remove <1..N>                      Remove step N
          step <1..N>                            Jump to step N of active sequence
          next | prev                            Advance or rewind active sequence
          highlight <control-id> [instruction]   Quick single-control highlight
          clear                                  Clear highlight, sequence, screen markers and manual page
          target                                 Read active HUD target JSON
          state | status                         Read full proxy, chord, calibration & device state JSON
          events [since-seq]                     Read structured decoded events since seq
          watch [--from <seq>] [--count <N>]     Stream live events as newline-delimited JSON
          calibrate <start|set <bl> <tr>|clear>  Calibrate Note-view pad positions for HUD display

        Screen Pointer (arrows over any app, e.g. openDAW in Chrome; click a marker to hide it):
          point <x> <y> [--box <W>x<H>] [--window <app|id>] [--px] [--text <t>] [--color <c>] [--add]
                                                 Point at global screen points, or window-relative
                                                 points (--window) / screenshot pixels (--window --px);
                                                 --box outlines a rect whose top-left is x,y; --add keeps
                                                 earlier markers and numbers them
          point clear                            Remove all screen markers
          windows [app|id]                       List on-screen windows with id, bounds and scale

        User Guide (official PDF, cached outside the repo; pages are 1-based PDF pages):
          manual status | fetch [--from <pdf>]   Show install state / download and verify the guide
          manual search <query> [--limit N]      Pages containing a phrase, with the matching line
          manual text <page>                     Plain text of one page
          manual image <page> [--find <t>]... [--box x,y,w,h]... [--scale N] [--out <png>]
                                                 Render a page PNG (boxes in page points, top-left)
          manual show <page> [--find <t>]... [--box x,y,w,h]... [--text <caption>]
                                                 Show the page to the user with highlights
          manual hide                            Close the manual viewer

        Launchpad Pro MK3 Control (when it is the active device; observe-only until claim):
          claim | release                        Enter or leave DAW mode (release also leaves Programmer)
          mode <live|programmer|session|note|chord|custom|sequencer|...>
                                                 Switch layout; Session needs DAW mode
          led <ctrl> <0..127|name|#hex> [steady|flash|pulse]
                                                 Palette-light a pad or button (DAW or Programmer mode)
          rgb <ctrl> <#hex|name|0..127>          Exact RGB light (Programmer mode)
          led-clear | identity                   Clear app lights / query firmware
          raw-midi <1..3 hex bytes> | raw-sysex <F0 ... F7 hex bytes>

        APC64 Proxy & Hardware Control:
          claim | release                        Enable or disable APC64 DAW host mode
          mode <session|overview|note|chord|drum|step-seq|project|custom>
          oled <0|1> <text>                      Write text (<=14 ASCII) to hardware OLED
          oled-color <0..127|name|#RRGGBB>       Set OLED backlight color
          led <ctrl> <0..127|name|#hex> [0..15]  Set physical pad/button LED
          led-clear                              Clear host-drawn LEDs
          strip-led <1..8> <0..4> [color] [val]  Set touch strip LED mode/color/value
          identity                               Query firmware version & serial via SysEx
          global                                 Read Global Settings via SysEx (0x17)
          global-set <key=value> ...             Guarded write (backup + read-back verify + rollback)
          project <0..24>                        Read Project slot via SysEx (0x13)
          project-pad <0..24> <pad> [flags...]   Guarded pad patch (backup + verify + rollback)
          project-strip <0..24> <1..8> [flags]   Guarded strip patch (backup + verify + rollback)
          backup [--all]                         Save Global + Slot 0 (or all 0..24) backups
          write-global <56 hex bytes>            Raw Global Settings write (0x18)
          write-project <0..24> <880 hex bytes>  Raw Project slot write (0x14)
          raw-midi <1..3 hex bytes>              Send raw MIDI channel message
          raw-sysex <F0 ... F7 hex bytes>        Send raw SysEx message
        """)
    }
}

private extension String {
    func pathCount(_ cString: UnsafePointer<CChar>) -> Int {
        utf8.count + 1
    }
}
