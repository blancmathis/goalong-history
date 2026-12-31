#if os(macOS)
    import AppKit
    import ApplicationServices
    import Carbon
    import Foundation
    import LocalHistoryCore

    struct AXRichContextCapture {
        let text: String
        let source: String
        let redacted: Bool
        let truncated: Bool
        let fingerprint: String
    }

    enum AXRichContextReader {
        private static let selectedText = "AXSelectedText" as CFString
        private static let role = "AXRole" as CFString
        private static let subrole = "AXSubrole" as CFString
        private static let title = "AXTitle" as CFString
        private static let description = "AXDescription" as CFString
        private static let value = "AXValue" as CFString
        private static let protectedContent = "AXProtectedContent" as CFString
        private static let children = "AXChildren" as CFString
        private static let visibleChildren = "AXVisibleChildren" as CFString
        private static let parent = "AXParent" as CFString

        static func capture(
            processIdentifier: pid_t,
            maximumCharacters: Int,
            maximumNodes: Int = 260
        ) -> AXRichContextCapture? {
            guard !IsSecureEventInputEnabled() else { return nil }
            let characterLimit = min(max(maximumCharacters, 256), 20_000)
            let nodeLimit = min(max(maximumNodes, 0), 600)
            let application = AXAccess.application(processIdentifier)
            AXAccess.setMessagingTimeout(application, 0.35)
            guard let window = AXReader.focusedWindow(for: application) else { return nil }

            var snippets: [String] = []
            var sources: [String] = []
            var rawCharacterCount = 0
            var truncated = false
            var addedVisibleText = false

            let focusedElement = AXReader.focusedElement(for: application)
            if let focused = focusedElement {
                let (focusedRole, focusedIsSecure) = identity(of: focused)
                if !focusedIsSecure {
                    if let selected = sanitized(
                        AXReader.string(focused, attribute: selectedText),
                        maximum: min(1_200, characterLimit)
                    ) {
                        snippets.append(selected)
                        sources.append("selected")
                        rawCharacterCount += selected.count
                    }
                    if shouldReadValue(role: focusedRole),
                        let focusedValue = sanitized(
                            AXReader.string(focused, attribute: value),
                            maximum: min(1_800, characterLimit)
                        )
                    {
                        snippets.append(focusedValue)
                        sources.append("focused")
                        rawCharacterCount += focusedValue.count
                    }
                }
            }

            if nodeLimit > 0 {
                // Start where the user is acting, then widen through its ancestors and
                // the window. For large browser/app trees, prefer visible children and
                // fall back to all children only when the app exposes no visible subset.
                // This raises useful text per AX call while keeping the same hard budgets.
                var queue: [AXUIElement] = []
                var enqueued = Set<CFHashCode>()
                func enqueue(_ element: AXUIElement) {
                    let identity = CFHash(element)
                    guard enqueued.insert(identity).inserted,
                        queue.count < nodeLimit * 2
                    else { return }
                    queue.append(element)
                }
                if let focusedElement {
                    enqueue(focusedElement)
                    var ancestor = AXReader.element(focusedElement, attribute: parent)
                    var depth = 0
                    while let current = ancestor, depth < 5 {
                        enqueue(current)
                        ancestor = AXReader.element(current, attribute: parent)
                        depth += 1
                    }
                }
                enqueue(window)
                var index = 0
                var visited = 0
                while index < queue.count,
                    visited < nodeLimit,
                    rawCharacterCount < characterLimit * 2
                {
                    let element = queue[index]
                    index += 1
                    visited += 1
                    let (elementRole, elementIsSecure) = identity(of: element)
                    guard !elementIsSecure else { continue }
                    if shouldReadVisibleText(role: elementRole) {
                        for candidate in visibleTexts(of: element) {
                            if let text = sanitized(candidate, maximum: 700) {
                                snippets.append(text)
                                rawCharacterCount += text.count
                                addedVisibleText = true
                            }
                        }
                    }

                    if shouldTraverseChildren(role: elementRole) {
                        let visible = AXReader.elements(
                            element,
                            attribute: visibleChildren
                        )
                        let descendants = visible.isEmpty
                            ? AXReader.elements(element, attribute: children)
                            : visible
                        for child in descendants { enqueue(child) }
                    }
                }
                if index < queue.count || rawCharacterCount >= characterLimit * 2 {
                    truncated = true
                }
            }
            if addedVisibleText { sources.append("visible") }

            var seen = Set<String>()
            var output: [String] = []
            var outputCount = 0
            for snippet in snippets {
                let key = normalized(snippet)
                guard key.count >= 3,
                    seen.insert(key).inserted,
                    !isGenericUIString(key)
                else { continue }
                let separatorCount = output.isEmpty ? 0 : 1
                let available = characterLimit - outputCount - separatorCount
                guard available > 24 else {
                    truncated = true
                    break
                }
                let bounded = snippet.count <= available
                    ? snippet
                    : String(snippet.prefix(available))
                output.append(bounded)
                outputCount += bounded.count + separatorCount
                if bounded.count < snippet.count {
                    truncated = true
                    break
                }
            }

            let joined = output.joined(separator: "\n")
            guard let cleaned = ActivitySemanticTextSanitizer.clean(
                joined,
                maximumLength: characterLimit
            ), cleaned.count >= 12 else { return nil }
            return AXRichContextCapture(
                text: cleaned,
                source: Array(Set(sources)).sorted().joined(separator: "+"),
                redacted: cleaned.contains("[REDACTED"),
                truncated: truncated || cleaned.count < joined.count,
                fingerprint: stableFingerprint(cleaned)
            )
        }

        private static func shouldReadValue(role: String) -> Bool {
            ["AXTextArea", "AXTextField", "AXDocument", "AXWebArea", "AXStaticText"]
                .contains(role)
        }

        private static func shouldReadVisibleText(role: String) -> Bool {
            [
                "AXStaticText", "AXHeading", "AXLink", "AXTextArea", "AXTextField",
                "AXDocument", "AXWebArea", "AXDescriptionList", "AXListItem",
            ].contains(role)
        }

        private static func shouldTraverseChildren(role: String) -> Bool {
            ![
                "AXStaticText", "AXHeading", "AXTextArea", "AXTextField",
            ].contains(role)
        }

        /// Up to 260 elements per capture, several captures a minute: role, protection and subrole come in one request when
        /// the application answers it, else one by one as before. No text is asked before this answer.
        private static func identity(of element: AXUIElement) -> (role: String, isSecure: Bool) {
            guard let values = AXAccess.copyAttributeValues(element, [role, protectedContent, subrole]) else {
                let elementRole = AXReader.string(element, attribute: role) ?? ""
                return (elementRole, isSecure(element, role: elementRole))
            }
            let elementRole = AXReader.text(values[0]) ?? ""
            let isProtected = (values[1] as? NSNumber)?.boolValue == true
            return (elementRole, isProtected || namesSecret(role: elementRole, subrole: AXReader.text(values[2])))
        }

        private static func visibleTexts(of element: AXUIElement) -> [String?] {
            let attributes = [title, description, value]
            if let values = AXAccess.copyAttributeValues(element, attributes) { return values.map { AXReader.text($0) } }
            return attributes.map { AXReader.string(element, attribute: $0) }
        }

        /// Password fields are `AXTextField` with the `AXSecureTextField` subrole (native and
        /// web); the role alone misses them when protected content is not reported.
        private static func isSecure(_ element: AXUIElement, role: String) -> Bool {
            if AXReader.bool(element, attribute: protectedContent) == true { return true }
            return namesSecret(role: role, subrole: AXReader.string(element, attribute: subrole))
        }

        private static func namesSecret(role: String, subrole: String?) -> Bool {
            let roleValue = [role, subrole ?? ""].joined(separator: " ").lowercased()
            return roleValue.contains("secure") || roleValue.contains("password")
        }

        private static func sanitized(_ value: String?, maximum: Int) -> String? {
            guard let cleaned = ActivitySemanticTextSanitizer.clean(
                value,
                maximumLength: maximum
            ), cleaned.count >= 3 else { return nil }
            return cleaned
        }

        private static func normalized(_ value: String) -> String {
            value
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }

        private static func isGenericUIString(_ value: String) -> Bool {
            let generic: Set<String> = [
                "back", "forward", "reload", "share", "close", "minimize", "zoom",
                "search", "new tab", "address and search bar", "toolbar", "sidebar",
                "window", "button",
            ]
            return generic.contains(value)
        }

        private static func stableFingerprint(_ value: String) -> String {
            var hash: UInt64 = 14_695_981_039_346_656_037
            for byte in value.utf8 {
                hash ^= UInt64(byte)
                hash &*= 1_099_511_628_211
            }
            return String(format: "%016llx", hash)
        }
    }
#endif
