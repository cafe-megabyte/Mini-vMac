//
//  DownloadSheet.swift
//  Mini vMac Mac
//

import AppKit

/// Shows the progress of a download.
final class DownloadSheet {
    private let panel = NSPanel(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
    private let progress = NSProgressIndicator()
    private let label = NSTextField(labelWithString: String(localized: "Connecting…"))
    private weak var host: NSWindow?

    var cancelHandler: (() -> Void)?

    init(fileName: String) {
        let title = NSTextField(labelWithString: String(localized: "Downloading “\(fileName)”"))
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        progress.minValue = 0
        progress.maxValue = 1
        progress.isIndeterminate = true
        progress.startAnimation(nil)
        label.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        label.textColor = .secondaryLabelColor
        let button = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancel))
        button.keyEquivalent = "\u{1b}"

        let footer = NSStackView(views: [label, button])
        footer.distribution = .equalSpacing
        let stack = NSStackView(views: [title, progress, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            progress.widthAnchor.constraint(equalToConstant: 380),
            footer.widthAnchor.constraint(equalTo: progress.widthAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
        ])
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
    }

    func begin(in window: NSWindow) {
        host = window
        window.beginSheet(panel)
    }

    func end() {
        host?.endSheet(panel)
        host = nil
    }

    func update(received: Int64, expected: Int64) {
        let style = ByteCountFormatStyle(style: .file)
        if expected > 0 {
            if progress.isIndeterminate {
                progress.stopAnimation(nil)
                progress.isIndeterminate = false
            }
            progress.doubleValue = Double(received) / Double(expected)
            label.stringValue = String(localized: "\(received.formatted(style)) of \(expected.formatted(style))",
                                       comment: "Progress of a download, for example “3 MB of 99 MB”")
        } else {
            label.stringValue = received.formatted(style)
        }
    }

    @objc private func cancel(_ sender: Any?) {
        cancelHandler?()
    }
}
