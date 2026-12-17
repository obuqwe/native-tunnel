import Darwin
import Foundation
import SharedIPC

private enum DaemonCLIError: Error, LocalizedError, Sendable {
    case unknownArgument(String)
    case missingValue(String)
    case invalidValue(option: String, value: String)
    case emptyPath(String)

    var errorDescription: String? {
        switch self {
        case .unknownArgument(let argument):
            return "Unknown argument: \(argument)"
        case .missingValue(let option):
            return "Missing value for \(option)"
        case .invalidValue(let option, let value):
            return "Invalid value for \(option): \(value)"
        case .emptyPath(let option):
            return "Path for \(option) must not be empty"
        }
    }
}

private struct DaemonConfiguration: Sendable {
    var socketPath = IPCConstants.socketPath
    var singBoxPath = "\(IPCConstants.daemonBinDir)/sing-box"
    var runDir = IPCConstants.daemonRunDir
    var ruleSetsDir = IPCConstants.daemonRuleSetDir
    var allowedUID: uid_t?
}

private let daemonUsage = """
Usage: nativevpnd [options]
  --socket <path>       Unix domain socket path (default: \(IPCConstants.socketPath))
  --sing-box <path>     sing-box binary path (default: \(IPCConstants.daemonBinDir)/sing-box)
  --run-dir <path>      Runtime directory (default: \(IPCConstants.daemonRunDir))
  --rulesets-dir <path> Rule-set directory (default: \(IPCConstants.daemonRuleSetDir))
  --allowed-uid <uid>   Additional UID allowed to connect when running as root
  --help                Show this help
"""

private func parseConfiguration(
    arguments: [String]
) throws -> DaemonConfiguration {
    var configuration = DaemonConfiguration()
    var index = 0

    while index < arguments.count {
        let argument = arguments[index]
        if argument == "--help" || argument == "-h" {
            print(daemonUsage)
            exit(EXIT_SUCCESS)
        }

        let option: String
        let value: String
        if argument.hasPrefix("--"), let equalsIndex = argument.firstIndex(of: "=") {
            option = String(argument[..<equalsIndex])
            value = String(argument[argument.index(after: equalsIndex)...])
        } else {
            option = argument
            guard option == "--socket"
                    || option == "--sing-box"
                    || option == "--run-dir"
                    || option == "--rulesets-dir"
                    || option == "--allowed-uid" else {
                throw DaemonCLIError.unknownArgument(argument)
            }
            index += 1
            guard index < arguments.count else {
                throw DaemonCLIError.missingValue(option)
            }
            value = arguments[index]
        }

        switch option {
        case "--socket":
            configuration.socketPath = try normalizedPath(value, option: option)
        case "--sing-box":
            configuration.singBoxPath = try normalizedPath(value, option: option)
        case "--run-dir":
            configuration.runDir = try normalizedPath(value, option: option)
        case "--rulesets-dir":
            configuration.ruleSetsDir = try normalizedPath(value, option: option)
        case "--allowed-uid":
            guard let parsed = UInt32(value) else {
                throw DaemonCLIError.invalidValue(option: option, value: value)
            }
            configuration.allowedUID = uid_t(parsed)
        default:
            throw DaemonCLIError.unknownArgument(argument)
        }

        index += 1
    }

    return configuration
}

private func normalizedPath(
    _ rawPath: String,
    option: String
) throws -> String {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
        throw DaemonCLIError.emptyPath(option)
    }
    let absolute: URL
    if trimmed.hasPrefix("/") {
        absolute = URL(fileURLWithPath: trimmed)
    } else {
        absolute = URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        .appendingPathComponent(trimmed)
    }
    return absolute.standardizedFileURL.path
}

do {
    let configuration = try parseConfiguration(
        arguments: Array(CommandLine.arguments.dropFirst())
    )

    _ = Darwin.signal(SIGPIPE, SIG_IGN)

    let networkRecovery = NetworkRecovery(runDir: configuration.runDir)
    let supervisor = try ProcessSupervisor(
        singBoxPath: configuration.singBoxPath,
        runDir: configuration.runDir,
        ruleSetsDir: configuration.ruleSetsDir,
        networkRecovery: networkRecovery
    )

    let server = DaemonServer(
        socketPath: configuration.socketPath,
        allowedUID: configuration.allowedUID,
        supervisor: supervisor,
        networkRecovery: networkRecovery
    )
    try server.start()
    dispatchMain()
} catch let error as DaemonCLIError {
    FileHandle.standardError.write(
        Data("nativevpnd: \(error.localizedDescription)\n\(daemonUsage)\n".utf8)
    )
    exit(64)
} catch {
    FileHandle.standardError.write(
        Data("nativevpnd: \(error.localizedDescription)\n".utf8)
    )
    exit(EXIT_FAILURE)
}
