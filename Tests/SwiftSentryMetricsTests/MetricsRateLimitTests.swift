@testable import SwiftSentryMetrics
import Testing

struct MetricsRateLimitTests {
    @Test
    func seconds_withLimitForMetrics_shouldBeLongestLimit() {
        #expect(RateLimit.seconds(
            rateLimits: ["60:error;trace_metric:organization, 120:trace_metric:project"],
            retryAfter: nil,
            isTooManyRequests: true
        ) == 120)
    }

    @Test
    func seconds_withLimitForAllCategories_shouldApply() {
        #expect(RateLimit.seconds(rateLimits: ["30::organization"], retryAfter: nil, isTooManyRequests: false) == 30)
    }

    @Test
    func seconds_withLimitForOtherCategories_shouldBeNil() {
        #expect(RateLimit.seconds(rateLimits: ["60:error:organization"], retryAfter: nil, isTooManyRequests: true) == nil)
    }

    @Test
    func seconds_withTooManyRequestsOnly_shouldUseRetryAfter() {
        #expect(RateLimit.seconds(rateLimits: [], retryAfter: "10", isTooManyRequests: true) == 10)
        #expect(RateLimit.seconds(rateLimits: [], retryAfter: nil, isTooManyRequests: true) == 60)
        #expect(RateLimit.seconds(rateLimits: [], retryAfter: nil, isTooManyRequests: false) == nil)
    }
}
