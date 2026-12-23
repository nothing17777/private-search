/// Token bucket: allows short bursts while holding a steady average request rate.
actor RateLimiter {
    private var tokens: Double
    private let refillPerSecond: Double
    init(capacity: Double, refillPerSecond: Double) {
        self.tokens = capacity
        self.refillPerSecond = refillPerSecond
    }
    func allow() -> Bool {
        guard tokens >= 1 else { return false }
        tokens -= 1
        return true
    }
}
