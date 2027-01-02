import Foundation

/// What is behind the rows of Settings.
enum SettingsPlace: Hashable { case about, bots, devices, notifications, look, sending, tokens, people, accounts, account(String), chatgpt, claude, addKey(Provider), addAddress, web, webService(WebService) }

/// The providers that a key can be for.
enum Provider: String, CaseIterable {
    case anthropic, openai, google, openrouter
    var name: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openai: "OpenAI"
        case .google: "Google"
        case .openrouter: "OpenRouter"
        }
    }
}

/// What the web is searched and read with.
enum WebService: String, CaseIterable {
    case parallel, searxng, firecrawl
    var name: String {
        switch self {
        case .parallel: "Parallel"
        case .searxng: "SearXNG"
        case .firecrawl: "Firecrawl"
        }
    }
}
