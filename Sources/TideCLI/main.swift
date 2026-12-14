import Foundation
import TideCore

public enum TideVersion {
    public static let current = "0.1.0-dev"
}

@main
struct TideCLIMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.contains("--version") || args.contains("-v") {
            print("tide-cli \(TideVersion.current)")
            return
        }
        print("""
        tide-cli \(TideVersion.current)
        Usage:
          tide-cli --version     Print CLI version
          tide-cli --help        Show this help
        """)
    }
}
