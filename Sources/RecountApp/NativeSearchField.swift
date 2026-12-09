import AppKit
import SwiftUI

/// A standard search field placed in the window toolbar, with repeatable Find focus on macOS 14.
struct NativeSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var focusRequest: Int
    @Binding var handledFocusRequest: Int
    var allowsRequestedFocus: Bool
    var onBeginEditing: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, handledFocusRequest: $handledFocusRequest)
    }

    func makeNSView(context: Context) -> ToolbarSearchField {
        let field = ToolbarSearchField()
        field.delegate = context.coordinator
        field.controlSize = .regular
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.onWindowReady = { [weak field, weak coordinator = context.coordinator] in
            guard let field else { return }
            coordinator?.scheduleFocus(in: field)
        }
        return field
    }

    func updateNSView(_ field: ToolbarSearchField, context: Context) {
        let coordinator = context.coordinator
        coordinator.text = $text
        coordinator.handledFocusRequest = $handledFocusRequest
        coordinator.focusRequest = focusRequest
        coordinator.allowsRequestedFocus = allowsRequestedFocus
        coordinator.onBeginEditing = onBeginEditing
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        if field.stringValue != text { field.stringValue = text }
        coordinator.scheduleFocus(in: field)
    }

    static func dismantleNSView(_ field: ToolbarSearchField, coordinator: Coordinator) {
        coordinator.allowsRequestedFocus = false
        field.onWindowReady = nil
        field.delegate = nil
    }

    @MainActor final class ToolbarSearchField: NSSearchField {
        var onWindowReady: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { onWindowReady?() }
        }
    }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        var handledFocusRequest: Binding<Int>
        var focusRequest = 0
        var allowsRequestedFocus = false
        var onBeginEditing: (() -> Void)?

        init(text: Binding<String>, handledFocusRequest: Binding<Int>) {
            self.text = text
            self.handledFocusRequest = handledFocusRequest
        }

        func scheduleFocus(in field: NSSearchField) {
            guard allowsRequestedFocus, focusRequest > handledFocusRequest.wrappedValue else { return }
            let request = focusRequest
            // Toolbar insertion and navigation may attach the field later in this update.
            DispatchQueue.main.async { [weak field, weak self] in
                guard let self, let field, self.allowsRequestedFocus,
                      self.focusRequest == request, request > self.handledFocusRequest.wrappedValue,
                      let window = field.window, !field.isHiddenOrHasHiddenAncestor,
                      window.makeFirstResponder(field) else { return }
                field.selectText(nil)
                self.handledFocusRequest.wrappedValue = request
            }
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            onBeginEditing?()
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            // The field editor can remain active when the user switches sections.
            onBeginEditing?()
            text.wrappedValue = field.stringValue
        }
    }
}
