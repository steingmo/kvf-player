import Foundation

private let feedFileRE = #/^/podcast/(video|audio)/\d+/(?:%20)*(.+?)(?:%20)*(?:\.(?:\d{3,4}|high))?\.(?:mp4|m4a|mp3)$/#

/// Where an episode from a feed can be played, the best first.
///
/// The feeds name a file, but for more than a quarter of the television episodes it is no
/// longer there. The stream that kvf.fo itself plays has the same name and has been there
/// for every one looked at, in better quality too. Radio files are all but always there.
/// Some names in the feeds have spaces around them that the real ones do not.
public func mediaAddresses(for file: URL) -> [URL] {
    guard file.host() == "vod.kringvarp.fo",
          let match = file.path(percentEncoded: true).wholeMatch(of: feedFileRE),
          let stream = URL(
            string: "https://vod.kringvarp.fo/redirect/\(match.1)/_definst_/smil:smil/\(match.1)/\(match.2).smil?type=m3u8")
    else { return [file] }
    return match.1 == "video" ? [stream, file] : [file, stream]
}
