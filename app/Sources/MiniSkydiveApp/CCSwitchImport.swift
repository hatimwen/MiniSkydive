import Foundation
import MiniSkydiveKit

/// Reads only the currently selected Codex provider in CC Switch when the user asks to import it.
enum CCSwitchImport {
    struct Result: Sendable {
        let baseURL: String
        let wireAPI: String
        let providerModel: String
        let apiKey: String
    }

    private static let script = #"""
    import json, pathlib, sqlite3, sys, tomllib
    root = pathlib.Path(sys.argv[1])
    settings = root / 'settings.json'
    selected = json.loads(settings.read_bytes()).get('currentProviderCodex') if settings.exists() else None
    db = sqlite3.connect((root / 'cc-switch.db').as_uri() + '?mode=ro', uri=True, timeout=1)
    query = "SELECT settings_config FROM providers WHERE app_type='codex' AND "
    rows = db.execute(query + ('id=?' if selected else 'is_current=1 LIMIT 2'), (selected,) if selected else ()).fetchall()
    db.close()
    if len(rows) != 1:
        sys.exit(2)
    record = json.loads(rows[0][0])
    key = (record.get('auth') or {}).get('OPENAI_API_KEY')
    if not isinstance(key, str) or not key.strip() or key.strip() == 'PROXY_MANAGED':
        sys.exit(3)
    try:
        cfg = tomllib.loads(record['config'])
        provider = cfg['model_providers'][cfg['model_provider']]
        wire = provider.get('wire_api', 'responses')
        if wire not in ('responses', 'chat', 'chat_completions'):
            sys.exit(4)
        api = dict(base_url=provider['base_url'], model=cfg.get('model') or '', wire_api=wire)
    except (KeyError, TypeError, ValueError):
        sys.exit(4)
    json.dump(dict(api=api, key=key.strip()), sys.stdout)
    """#

    static func current(databaseRoot root: URL? = nil) throws -> Result {
        let root = root ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cc-switch")
        guard let python = BrainLauncher.integrationPythonExecutable() else { throw ImportError.runtimeUnavailable }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-I", "-B", "-c", script, root.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw ImportError.unavailable }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        switch process.terminationStatus {
        case 0: return try decode(data)
        case 2: throw ImportError.noProvider
        case 3: throw ImportError.noKey
        case 4: throw ImportError.invalid
        default: throw ImportError.unavailable
        }
    }

    private static func decode(_ data: Data) throws -> Result {
        struct Record: Decodable {
            struct API: Decodable {
                let baseURL: String
                let model: String
                let wireAPI: String
                enum CodingKeys: String, CodingKey {
                    case baseURL = "base_url"
                    case model
                    case wireAPI = "wire_api"
                }
            }
            let api: API
            let key: String
        }
        guard let record = try? JSONDecoder().decode(Record.self, from: data),
              !record.key.isEmpty,
              record.key.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URLComponents(string: record.api.baseURL),
              url.host?.isEmpty == false,
              url.scheme?.lowercased() == "https" || (url.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "::1"].contains(url.host?.lowercased() ?? "")),
              url.query == nil, url.fragment == nil, url.user == nil, url.password == nil,
              record.api.wireAPI == "responses" || ["chat", "chat_completions"].contains(record.api.wireAPI)
        else { throw ImportError.invalid }
        return Result(
            baseURL: record.api.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
            wireAPI: record.api.wireAPI == "responses" ? "responses" : "chat_completions",
            providerModel: record.api.model,
            apiKey: record.key
        )
    }

    enum ImportError: Error, LocalizedError {
        case runtimeUnavailable
        case unavailable
        case noProvider
        case noKey
        case invalid

        var message: String {
            switch self {
            case .runtimeUnavailable: return "Python runtime unavailable. Install MiniSkydive first."
            case .unavailable: return "Could not read the local CC Switch database."
            case .noProvider: return "Select a Codex provider in CC Switch first."
            case .noKey: return "The selected provider has no API key."
            case .invalid: return "Check the URL, model and API type in CC Switch."
            }
        }

        var errorDescription: String? { message }
    }
}
