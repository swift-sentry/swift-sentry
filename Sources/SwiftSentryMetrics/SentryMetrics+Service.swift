#if ServiceLifecycleSupport
public import ServiceLifecycle

extension SentryMetrics: Service {
    /// Runs ``processMetrics()`` and calls ``finish()`` on graceful shutdown, so buffered metrics are sent before
    /// the service returns.
    public func run() async throws {
        await withGracefulShutdownHandler {
            await self.processMetrics()
        } onGracefulShutdown: {
            self.finish()
        }
    }
}
#endif
