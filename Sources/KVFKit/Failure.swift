import Foundation

/// Why something would not load or play, in terms a viewer can act on. tvOS has no
/// Faroese, so the system's own descriptions come out in English.
public enum Failure: Equatable, Sendable {
    case offline, unreachable, forbidden, missing, server, unknown

    /// `logComment` is AVPlayer's error-log text ("HTTP 404: File Not Found"); for
    /// HLS that is the only place the real status shows up.
    public init(_ error: Error?, logComment: String? = nil) {
        if case .status(_, let code)? = error as? HTTPError {
            self = Self.status(code)
            return
        }
        if let comment = logComment, let match = comment.firstMatch(of: #/HTTP (\d{3})/#),
           let code = Int(match.1) {
            self = Self.status(code)
            return
        }

        // AVFoundation wraps the network error that caused the failure.
        var current = error as NSError?
        while let candidate = current {
            if candidate.domain == NSURLErrorDomain {
                self = Self.urlError(candidate.code)
                return
            }
            current = candidate.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        self = .unknown
    }

    private static func status(_ code: Int) -> Failure {
        switch code {
        case 401, 403, 451: .forbidden
        case 404, 410: .missing
        case 429, 500...: .server
        default: .unknown
        }
    }

    private static func urlError(_ code: Int) -> Failure {
        switch code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed:
            .offline
        case NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
            .unreachable
        case NSURLErrorNoPermissionsToReadFile, NSURLErrorUserAuthenticationRequired: .forbidden
        case NSURLErrorFileDoesNotExist, NSURLErrorResourceUnavailable: .missing
        case NSURLErrorBadServerResponse: .server
        default: .unknown
        }
    }

    public func message(live: Bool = false) -> String {
        switch self {
        case .offline: "Einki netsamband. Kanna netið og royn aftur."
        case .unreachable: "Ambætarin svarar ikki. Royn aftur um eina løtu."
        case .forbidden: "Atgongd noktað. Sendingin er kanska bara tøk í Føroyum."
        case .missing: live ? "Rásin sendir ikki í løtuni." : "Sendingin er ikki tøk longur."
        case .server: "Ambætarin hevur trupulleikar í løtuni. Royn aftur um eina løtu."
        case .unknown: "Okkurt gekk galið. Royn aftur um eina løtu."
        }
    }
}

/// For the screens that read kvf.fo: our own errors already explain themselves.
public func loadFailureMessage(_ error: Error) -> String {
    if let error = error as? FeedError { return error.localizedDescription }
    return Failure(error).message()
}
