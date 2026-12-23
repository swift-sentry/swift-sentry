import Foundation
import NIOConcurrencyHelpers
@testable import SwiftSentryMetrics

/// Keeps the envelopes it's asked to send, and answers with `response`.
final class MockMetricsTransport: MetricsTransport {
    private let state: NIOLockedValueBox<(envelopes: [Data], response: MetricsTransportResponse)>

    init(response: MetricsTransportResponse = .init(status: 200)) {
        state = NIOLockedValueBox((envelopes: [], response: response))
    }

    var envelopes: [Data] {
        state.withLockedValue { $0.envelopes }
    }

    /// The metrics of each envelope, as JSON objects.
    var batches: [[[String: Any]]] {
        envelopes.map { envelope in
            let payload = envelope.split(separator: UInt8(ascii: "\n"))[2]
            let json = try? JSONSerialization.jsonObject(with: Data(payload)) as? [String: Any]
            return json?["items"] as? [[String: Any]] ?? []
        }
    }

    func send(envelope: Data) async throws -> MetricsTransportResponse {
        state.withLockedValue { state in
            state.envelopes.append(envelope)
            return state.response
        }
    }
}

extension SentryMetrics {
    static func make(
        transport: MockMetricsTransport,
        maxBatchSize: Int = 100,
        maxBufferSize: Int = 10000
    ) -> SentryMetrics {
        SentryMetrics(
            transport: transport,
            release: "abc123",
            environment: "Test",
            flushInterval: .seconds(60),
            maxBatchSize: maxBatchSize,
            maxBufferSize: maxBufferSize,
            logger: nil
        )
    }
}
