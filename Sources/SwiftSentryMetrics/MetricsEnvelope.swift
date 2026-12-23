import Foundation

/// Builds the envelope that sends a batch of metrics: one `trace_metric` item, as sent by the official SDKs.
///
/// ```
/// {"sent_at":"2026-12-23T10:00:00Z"}
/// {"type":"trace_metric","item_count":2,"content_type":"application/vnd.sentry.items.trace-metric+json","length":…}
/// {"items":[{…},{…}]}
/// ```
enum MetricsEnvelope {
    static let itemType = "trace_metric"
    static let contentType = "application/vnd.sentry.items.trace-metric+json"
    /// The rate limit category of metrics in `X-Sentry-Rate-Limits`.
    static let rateLimitCategory = "trace_metric"

    private struct Header: Encodable {
        let sentAt: String

        enum CodingKeys: String, CodingKey {
            case sentAt = "sent_at"
        }
    }

    private struct ItemHeader: Encodable {
        let type: String
        let itemCount: Int
        let contentType: String
        let length: Int

        enum CodingKeys: String, CodingKey {
            case type
            case itemCount = "item_count"
            case contentType = "content_type"
            case length
        }
    }

    private struct Payload: Encodable {
        let items: [SentryMetric]
    }

    static func data(for metrics: [SentryMetric], sentAt: Date = Date()) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let payload = try encoder.encode(Payload(items: metrics))
        let header = try encoder.encode(Header(sentAt: sentAt.formatted(.iso8601)))
        let itemHeader = try encoder.encode(
            ItemHeader(type: itemType, itemCount: metrics.count, contentType: contentType, length: payload.count)
        )
        let newline = Data("\n".utf8)
        return header + newline + itemHeader + newline + payload
    }
}

/// How long Sentry asks not to send metrics, from a response's `X-Sentry-Rate-Limits` or `Retry-After` header.
enum RateLimit {
    /// - Parameters:
    ///   - rateLimits: The values of `X-Sentry-Rate-Limits`: `<retry after>:<categories>:…`, comma separated,
    ///     where an empty list of categories means all categories.
    ///   - retryAfter: The value of `Retry-After`, used for a `429` without `X-Sentry-Rate-Limits`.
    ///   - isTooManyRequests: Whether the response is `429 Too Many Requests`.
    /// - Returns: The seconds to wait before sending metrics again, or `nil` if metrics aren't limited.
    static func seconds(rateLimits: [String], retryAfter: String?, isTooManyRequests: Bool) -> Double? {
        let limits = rateLimits
            .flatMap { $0.split(separator: ",") }
            .compactMap { limit -> Double? in
                let components = limit.trimmingCharacters(in: .whitespaces).split(
                    separator: ":",
                    omittingEmptySubsequences: false
                )
                guard components.count >= 2, let seconds = Double(components[0]) else { return nil }
                let categories = components[1].split(separator: ";")
                guard categories.isEmpty || categories.contains(Substring(MetricsEnvelope.rateLimitCategory)) else {
                    return nil
                }
                return seconds
            }
        if let longest = limits.max() {
            return longest
        }
        guard isTooManyRequests, rateLimits.isEmpty else { return nil }
        return retryAfter.flatMap(Double.init) ?? 60
    }
}
