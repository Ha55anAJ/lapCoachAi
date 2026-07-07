// GPXBuilder.swift
// LapCoachAI — pure GPX 1.1 document builder from recorded GPS samples, so a session can be shared
// into any analysis tool (Telemetry Overlay, RaceRender, Google Earth…). Absolute timestamps come
// from the session's wall-clock anchor + each sample's session-relative t.

import Foundation

enum GPXBuilder {
    /// Build a GPX 1.1 document. Samples with invalid fixes (horizontalAccuracy < 0) are skipped.
    static func document(trackName: String, samples: [GPSSample], anchorWallEpoch: Double) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var points = ""
        for s in samples where s.horizontalAccuracy >= 0 {
            let time = fmt.string(from: Date(timeIntervalSince1970: anchorWallEpoch + s.t))
            points += """
                  <trkpt lat="\(s.latitude)" lon="\(s.longitude)">
                    <ele>\(s.altitude)</ele>
                    <time>\(time)</time>
                  </trkpt>\n
            """
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="LapCoachAI" xmlns="http://www.topografix.com/GPX/1/1">
          <trk>
            <name>\(escape(trackName))</name>
            <trkseg>
        \(points)    </trkseg>
          </trk>
        </gpx>
        """
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
