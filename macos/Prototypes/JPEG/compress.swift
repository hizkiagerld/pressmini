import Foundation

@main
enum JPEGCommand {
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 3 else {
            FileHandle.standardError.write(Data("Usage: compress-jpeg <input.jpg> <output.jpg>\n".utf8))
            exit(2)
        }
        let input = URL(fileURLWithPath: arguments[1])
        let output = URL(fileURLWithPath: arguments[2])
        guard CompressionFile(output)?.format == .jpeg else {
            FileHandle.standardError.write(Data("Use a .jpg or .jpeg extension for the output.\n".utf8))
            exit(2)
        }
        do {
            switch try JPEGCompressor.compress(input) {
            case .alreadyBelowLimit(let contents):
                print("Already under 1 MB: \(contents.data.count) bytes. Use the original.")
            case .aboveLimit(let bytes):
                FileHandle.standardError.write(Data("Smallest result: \(bytes) bytes.\n".utf8))
                exit(1)
            case .compressed(let jpeg):
                try jpeg.contents.data.write(to: output, options: .withoutOverwriting)
                print("\(jpeg.originalBytes) → \(jpeg.contents.data.count) bytes | \(jpeg.originalWidth) × \(jpeg.originalHeight) → \(jpeg.preview.width) × \(jpeg.preview.height) px | quality \(jpeg.quality)")
            }
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
