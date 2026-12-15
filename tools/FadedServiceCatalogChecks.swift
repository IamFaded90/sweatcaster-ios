// Standalone Foundation-only check. Append to App/FadedServiceCatalog.swift and run using swift -.
let integrated = FadedServiceCatalog.services
let suggestions = FadedServiceCatalog.suggestions
let ids = (integrated + suggestions).map(\.id)
precondition(integrated.count == 12 && suggestions.count == 244)
precondition(ids.count == Set(ids).count)
precondition(integrated.allSatisfy { $0.route != nil && $0.example != nil })
precondition(suggestions.allSatisfy { $0.route == nil && !$0.connection.isEmpty })
precondition(Set(ids).isDisjoint(with: ["meta-ads", "instagram", "trypost", "apple-apps", "paper"]))
precondition(FadedServiceCatalog.results("NOTION noter", category: .documents, integrated: true).first?.route == .composio("notion"))
precondition(FadedServiceCatalog.results("Nvidia", category: nil, integrated: true).first?.route == .cloud)
precondition(FadedServiceCatalog.results("kalender", category: nil, integrated: true).contains { $0.route == .apple })
precondition(FadedServiceCatalog.results("Canva", category: .design, integrated: true).isEmpty)
precondition(FadedServiceCatalog.results("canva", category: .design, integrated: false).first?.id == "canva")
precondition(FadedServiceCatalog.results("skrivebord", category: .coding, integrated: true).isEmpty)
print("OK", integrated.count, "routes,", suggestions.count, "offline ideas")
