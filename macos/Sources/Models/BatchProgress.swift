struct BatchProgress {
    let total: Int
    var compressed = 0
    var skipped = 0
    var failed = 0

    var remaining: Int { total - compressed - skipped - failed }
    var fraction: Double { total == 0 ? 0 : Double(compressed) / Double(total) }
    var percent: Int { Int(fraction * 100) }
}
