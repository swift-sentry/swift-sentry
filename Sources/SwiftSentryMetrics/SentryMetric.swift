public import Foundation

/// A single metric for Sentry's Application Metrics.
///
/// Sent in a `trace_metric` envelope item, in the format of the official Sentry SDKs (see `SentryMetric` in
/// sentry-cocoa). Sentry aggregates the values: a counter is sent once for every increment, not as a total.
public struct SentryMetric: Sendable, Equatable {
    public enum Value: Sendable, Equatable {
        /// An increment of a counter.
        case counter(Int64)
        /// The current value of something, such as a queue length.
        case gauge(Double)
        /// One sample of a distribution, such as a duration.
        case distribution(Double)
    }

    public enum Attribute: Sendable, Equatable {
        case string(String)
        case boolean(Bool)
        case integer(Int64)
        case double(Double)
    }

    public var timestamp: Date
    public var name: String
    public var value: Value
    /// The unit of the value, such as `nanosecond` or `byte`.
    public var unit: String?
    /// The trace the metric belongs to: 32 hexadecimal characters.
    public var traceID: String
    /// The span the metric belongs to: 16 hexadecimal characters.
    public var spanID: String?
    public var attributes: [String: Attribute]

    public init(
        timestamp: Date = Date(),
        name: String,
        value: Value,
        unit: String? = nil,
        traceID: String? = nil,
        spanID: String? = nil,
        attributes: [String: Attribute] = [:]
    ) {
        self.timestamp = timestamp
        self.name = name
        self.value = value
        self.unit = unit
        self.traceID = traceID ?? Self.randomTraceID()
        self.spanID = spanID
        self.attributes = attributes
    }

    /// A random trace ID, for a metric that isn't recorded as part of a trace.
    static func randomTraceID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

extension SentryMetric: Encodable {
    private enum CodingKeys: String, CodingKey {
        case timestamp
        case traceID = "trace_id"
        case spanID = "span_id"
        case name
        case type
        case value
        case unit
        case attributes
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Seconds since 1970, whatever date encoding strategy the encoder has.
        try container.encode(timestamp.timeIntervalSince1970, forKey: .timestamp)
        try container.encode(traceID, forKey: .traceID)
        try container.encodeIfPresent(spanID, forKey: .spanID)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(unit, forKey: .unit)
        try container.encode(attributes, forKey: .attributes)
        switch value {
        case .counter(let value):
            try container.encode("counter", forKey: .type)
            try container.encode(value, forKey: .value)
        case .gauge(let value):
            try container.encode("gauge", forKey: .type)
            try container.encode(value, forKey: .value)
        case .distribution(let value):
            try container.encode("distribution", forKey: .type)
            try container.encode(value, forKey: .value)
        }
    }
}

extension SentryMetric.Attribute: Encodable {
    private enum CodingKeys: String, CodingKey {
        case type
        case value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .string(let value):
            try container.encode("string", forKey: .type)
            try container.encode(value, forKey: .value)
        case .boolean(let value):
            try container.encode("boolean", forKey: .type)
            try container.encode(value, forKey: .value)
        case .integer(let value):
            try container.encode("integer", forKey: .type)
            try container.encode(value, forKey: .value)
        case .double(let value):
            try container.encode("double", forKey: .type)
            try container.encode(value, forKey: .value)
        }
    }
}
