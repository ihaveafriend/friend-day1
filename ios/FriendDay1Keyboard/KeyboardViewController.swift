import FriendDay1Shared
import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    private var host: UIHostingController<KeyboardRootView>?
    private var pollTimer: Timer?
    private var heightConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 2 / 255, green: 2 / 255, blue: 8 / 255, alpha: 1)

        let host = UIHostingController(rootView: makeRootView())
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
        self.host = host

        let height = view.heightAnchor.constraint(equalToConstant: 268)
        height.priority = .defaultHigh
        height.isActive = true
        heightConstraint = height
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        startPollingTranscript()
        reloadKeyboard()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func makeRootView() -> KeyboardRootView {
        KeyboardRootView(
            insertText: { [weak self] text in
                self?.textDocumentProxy.insertText(text)
            },
            deleteBackward: { [weak self] in
                self?.textDocumentProxy.deleteBackward()
            },
            openHostApp: { [weak self] path in
                self?.openHostApp(path: path)
            },
            completeCurrent: { [weak self] in
                self?.completeCurrentTask()
            },
            switchKeyboard: { [weak self] in
                self?.advanceToNextInputMode()
            },
            needsInputModeSwitchKey: needsInputModeSwitchKey
        )
    }

    private func reloadKeyboard() {
        host?.rootView = makeRootView()
    }

    private func completeCurrentTask() {
        guard let task = AppGroupStore.shared.currentTask else { return }
        AppGroupStore.shared.complete(taskID: task.id)
        reloadKeyboard()
        Task {
            try? await APIClient.shared.completeRemote(taskID: task.id)
        }
    }

    private func startPollingTranscript() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            if let text = AppGroupStore.shared.consumePendingTranscript(), !text.isEmpty {
                self?.textDocumentProxy.insertText(text)
            }
        }
    }

    private func openHostApp(path: String) {
        guard let url = URL(string: "\(FriendDay1Config.urlScheme)://\(path)") else { return }
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }
}
