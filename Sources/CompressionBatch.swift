import Foundation

enum CompressionBatch {
    static let maximumFileCount = 50
    static let limitMessage = "You cannot compress more than \(maximumFileCount) files at once."

    // Each active file needs its own decoded images or PDF engine process.
    private static let parallelLimit = min(3, ProcessInfo.processInfo.activeProcessorCount)

    @MainActor
    static func run<Input: Sendable, Output: Sendable>(
        _ inputs: [Input],
        onStart: (Input) -> Void = { _ in },
        operation: @escaping @Sendable (Input) async -> Output,
        onFinish: (Input, Output) -> Void
    ) async {
        await withTaskGroup(of: (Input, Output).self) { group in
            var remaining = inputs.makeIterator()

            @MainActor
            func startNext() {
                guard !Task.isCancelled, let input = remaining.next() else { return }
                let started = group.addTaskUnlessCancelled(priority: .userInitiated) {
                    (input, await operation(input))
                }
                if started { onStart(input) }
            }

            for _ in 0..<min(parallelLimit, inputs.count) { startNext() }
            while let (input, output) = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                onFinish(input, output)
                startNext()
            }
        }
    }
}
