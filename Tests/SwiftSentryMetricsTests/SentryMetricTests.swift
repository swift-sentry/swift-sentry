import Foundation
@testable import SwiftSentryMetrics
import Testing

@Suite
struct SentryMetricTests {
    private func json(_ metric: SentryMetric) throws -> [String: Any] {
        let data = try JSONEncoder().encode(metric)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test
    func encode_counter_shouldMatchSentryFormat() throws {
        // Arrange
        let sut = SentryMetric(
            timestamp: Date(timeIntervalSince1970: 1_766_480_400.5),
            name: "bff_unreported_events_total",
            value: .counter(2),
            traceID: "0123456789abcdef0123456789abcdef",
            attributes: ["event": .string("Not found for programByGuid"), "retry": .boolean(true)]
        )

        // Act
        let json = try json(sut)

        // Assert
        #expect(json["timestamp"] as? Double == 1_766_480_400.5)
        #expect(json["trace_id"] as? String == "0123456789abcdef0123456789abcdef")
        #expect(json["span_id"] == nil)
        #expect(json["name"] as? String == "bff_unreported_events_total")
        #expect(json["type"] as? String == "counter")
        #expect(json["value"] as? Int == 2)
        #expect(json["unit"] == nil)
        let attributes = try #require(json["attributes"] as? [String: [String: Any]])
        #expect(attributes["event"]?["type"] as? String == "string")
        #expect(attributes["event"]?["value"] as? String == "Not found for programByGuid")
        #expect(attributes["retry"]?["type"] as? String == "boolean")
        #expect(attributes["retry"]?["value"] as? Bool == true)
    }

    @Test
    func encode_distribution_shouldHaveTypeValueAndUnit() throws {
        // Arrange
        let sut = SentryMetric(name: "duration", value: .distribution(1.5), unit: "nanosecond", spanID: "0123456789abcdef")

        // Act
        let json = try json(sut)

        // Assert
        #expect(json["type"] as? String == "distribution")
        #expect(json["value"] as? Double == 1.5)
        #expect(json["unit"] as? String == "nanosecond")
        #expect(json["span_id"] as? String == "0123456789abcdef")
    }

    @Test
    func init_withoutTraceID_shouldUseRandomTraceID() {
        // Act
        let sut = SentryMetric(name: "name", value: .gauge(1))

        // Assert
        #expect(sut.traceID.count == 32)
        #expect(sut.traceID.allSatisfy { $0.isHexDigit })
    }

    @Test
    func envelope_shouldHaveHeaderItemHeaderAndItems() throws {
        // Arrange
        let metrics = [SentryMetric(name: "a", value: .counter(1)), SentryMetric(name: "b", value: .counter(1))]

        // Act
        let data = try MetricsEnvelope.data(for: metrics)

        // Assert
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { Data($0) }
        #expect(lines.count == 3)
        let header = try #require(JSONSerialization.jsonObject(with: lines[0]) as? [String: Any])
        #expect(header["sent_at"] is String)
        let itemHeader = try #require(JSONSerialization.jsonObject(with: lines[1]) as? [String: Any])
        #expect(itemHeader["type"] as? String == "trace_metric")
        #expect(itemHeader["item_count"] as? Int == 2)
        #expect(itemHeader["content_type"] as? String == "application/vnd.sentry.items.trace-metric+json")
        #expect(itemHeader["length"] as? Int == lines[2].count)
        let payload = try #require(JSONSerialization.jsonObject(with: lines[2]) as? [String: Any])
        #expect((payload["items"] as? [[String: Any]])?.compactMap { $0["name"] as? String } == ["a", "b"])
    }
}
