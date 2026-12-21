import UIKit
import UniformTypeIdentifiers

final class ShareController: UIViewController {
    private let preview = UITextView()
    private let confirm = UIButton(type: .system)
    private let status = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        status.numberOfLines = 0
        status.text = "Gennemse teksten. Åbn derefter FadedAI Test for at vælge, om den skal føjes til en kladde."
        preview.isEditable = false
        preview.font = .preferredFont(forTextStyle: .body)
        confirm.setTitle("Gem til gennemgang i FadedAI Test", for: .normal)
        confirm.isEnabled = false
        confirm.addTarget(self, action: #selector(save), for: .touchUpInside)
        let cancel = UIButton(type: .system)
        cancel.setTitle("Annuller", for: .normal)
        cancel.addTarget(self, action: #selector(stop), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [status, preview, confirm, cancel])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -16)
        ])
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        guard providers.count == 1, let provider = providers.first else { invalid(); return }
        if provider.canLoadObject(ofClass: NSURL.self) {
            provider.loadObject(ofClass: NSURL.self) { [weak self] value, _ in
                let link = (value as? NSURL)?.absoluteString
                DispatchQueue.main.async {
                    guard let link, let url = URL(string: link), ["https","http"].contains(url.scheme ?? ""),
                          url.host != nil, url.user == nil, url.password == nil else { self?.invalid(); return }
                    self?.showDraft(link)
                }
            }
        } else if provider.canLoadObject(ofClass: NSString.self) {
            provider.loadObject(ofClass: NSString.self) { [weak self] value, _ in
                let text = value as? String
                DispatchQueue.main.async { self?.showDraft(text ?? "") }
            }
        } else { invalid() }
    }

    private func invalid() {
        status.text = "Vælg én webadresse eller et tekstuddrag på højst 64 KB."
    }

    private func showDraft(_ value: String) {
        guard let text = try? LabSharedSlot.validate(value) else { invalid(); return }
        preview.text = text
        confirm.isEnabled = true
    }

    @objc private func save() {
        do {
            try LabSharedSlot.publish(preview.text, to: LabSharedSlot.location())
            confirm.isEnabled = false
            extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        } catch {
            status.text = "Kunne ikke gemme. Gennemgå først en ventende deling i Test, og kontrollér adgangen til delt lager."
        }
    }

    @objc private func stop() {
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }
}
