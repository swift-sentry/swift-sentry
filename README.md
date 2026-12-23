# SwiftSentry

![Swift 6](https://img.shields.io/badge/Swift-5-orange.svg) ![SPM](https://img.shields.io/badge/SPM-compatible-green.svg) ![Platforms](https://img.shields.io/badge/Platforms-macOS%20Linux-green.svg) [![Test](https://github.com/swift-sentry/swift-sentry/actions/workflows/test.yml/badge.svg)](https://github.com/swift-sentry/swift-sentry/actions/workflows/test.yml) [![codebeat badge](https://codebeat.co/badges/b4f3753c-c753-4479-8bc2-53fb5892093f)](https://codebeat.co/projects/github-com-swift-sentry-swift-sentry-main)

Log messages from Swift to Sentry following [SwiftLog](https://github.com/apple/swift-log).

## Usage
1. Add `SwiftSentry` as a dependency to your `Package.swift`

```swift
  dependencies: [
    .package(name: "SwiftSentry", url: "https://github.com/swift-sentry/swift-sentry.git", from: "2.0.0")
  ],
  targets: [
    .target(name: "MyApp", dependencies: ["SwiftSentry"])
  ]
```

2. Configure Logging system

```swift
import Logging
import SwiftSentry

let sentry = Sentry(dsn: "<Your Sentry DSN String>")
let sentryTask = Task { await sentry.processEvents() }

// Add sentry to logger and set the minimum log level to `.error`
LoggingSystem.bootstrap { label in
    MultiplexLogHandler([
        SentryLogHandler(label: label, sentry: sentry, level: .error),
        StreamLogHandler.standardOutput(label: label)
    ])
}
```

If your application already uses a `EventLoopGroup` it is recommended to share it with SwiftSentry:

```swift
let sentry = try Sentry(
  dsn: "<Your Sentry DSN String>",
  httpClient: HTTPClient(eventLoopGroupProvider: .shared(eventLoopGroup))
)
```

3. Send logs

```swift
var logger = Logger(label: "com.example.MyApp.main")
logger.critical("Something went wrong!")
```

The metadata of the logger will be sent as tags to sentry.

```swift
logger[metadataKey: "note"] = .string("some usefull information")
```


## Metrics

The `SwiftSentryMetrics` library sends [swift-metrics](https://github.com/apple/swift-metrics) to Sentry's [Application Metrics](https://docs.sentry.io/product/metrics/), as `trace_metric` envelope items in the format of the official Sentry SDKs. Sentry doesn't accept OpenTelemetry (OTLP) metrics.

```swift
  targets: [
    .target(name: "MyApp", dependencies: [
      .product(name: "SwiftSentryMetrics", package: "swift-sentry"),
    ])
  ]
```

```swift
import Metrics
import SwiftSentryMetrics

let metrics = try SentryMetrics(dsn: "<Your Sentry DSN String>", release: "1.0.0", environment: "production")
let metricsTask = Task { await metrics.processMetrics() }

MetricsSystem.bootstrap(SentryMetricsFactory(metrics: metrics))

Counter(label: "orders_total", dimensions: [("country", "NL")]).increment()
```

- Counters are sent as `counter` metrics, one per increment; Sentry adds them up.
- Timers and recorders that aggregate are sent as `distribution` metrics (timers in nanoseconds), other recorders and meters as `gauge` metrics.
- Dimensions are sent as attributes, and the release and environment as `sentry.release` and `sentry.environment`.
- Metrics are buffered and sent in batches of up to 100, every 5 seconds or as soon as a batch is full. Call `finish()` to send the remaining metrics and end `processMetrics()`. With the `ServiceLifecycleSupport` trait, add `metrics` to a `ServiceGroup` instead, which does that on graceful shutdown.
- Metrics are dropped while Sentry rate limits the `trace_metric` category, when the buffer is full, or when a request fails.

Libraries can record metrics of their own: Vapor, for example, records two for every request. Pass `isIncluded` to send only some labels, and `traceID` to link a metric to the current trace (Sentry requires a trace ID; without one a random ID is sent):

```swift
MetricsSystem.bootstrap(SentryMetricsFactory(
    metrics: metrics,
    isIncluded: { $0.hasPrefix("myapp_") },
    traceID: { currentTraceID }
))
```

## Running tests

```sh
swift test
```

### Integration tests
The integration tests in `IntegrationTests.swift` send real envelopes to a Sentry-compatible server. They only run if the environment variable `SENTRY_INTEGRATION_DSN` contains a DSN; otherwise the suite is skipped. A dedicated variable is used instead of `SENTRY_DSN` so test events never reach a project that happens to be configured in your environment.

`compose.yml` starts a local [GlitchTip](https://glitchtip.com) server, which implements the Sentry ingest protocol. It needs Docker (or Podman) with Compose.

```sh
# Start the server; returns once it is healthy (~15 s)
docker compose up -d --wait

# Look up the DSN of the bootstrapped project
export SENTRY_INTEGRATION_DSN=$(curl -s \
  -H "Authorization: Bearer $(printf 'd%.0s' {1..64})" \
  http://localhost:8000/api/0/projects/org/project/keys/ | jq -r '.[0].dsn.public')

swift test

# Stop the server and discard its data
docker compose down -v
```

The server keeps its data in memory only, so its DSN changes every time the containers are recreated. Look it up again after each `docker compose up`.

To inspect the received events, log in at http://localhost:8000 with `test@example.com` / `admin_pass`. If port 8000 is already taken, start the server with `SENTRY_PORT=8001 docker compose up -d --wait` and use that port in the commands above.

You can also point `SENTRY_INTEGRATION_DSN` at a real Sentry project. Use a project meant for testing, because every test run creates events there.

GlitchTip doesn't support metrics, so the metrics integration test (`SentryMetricsIntegrationTests.swift`) uses its own variable, `SENTRY_METRICS_INTEGRATION_DSN`, which needs the DSN of a real Sentry project. It sends a counter, a distribution and a gauge with the environment `integration-test`; find them under Explore → Metrics.

```sh
SENTRY_METRICS_INTEGRATION_DSN="<DSN>" swift test --filter SentryMetricsIntegrationTests
```

# TODO
- Additional repository `SentryVapor` to abtract logging with vapor requests. E.g. log hostnames, url, request-id
- Add support for [swift-distributed-tracing](https://github.com/apple/swift-distributed-tracing)
- Add support for missing sentry types
- Allow creating `Sentry` from a `ConfigReader`
