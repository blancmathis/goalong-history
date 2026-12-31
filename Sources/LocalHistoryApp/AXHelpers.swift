#if os(macOS)
    import ApplicationServices
    import Foundation
    import LocalHistoryCore

    private enum AXAttribute {
        static let role = "AXRole" as CFString
        static let subrole = "AXSubrole" as CFString
        static let title = "AXTitle" as CFString
        static let description = "AXDescription" as CFString
        static let roleDescription = "AXRoleDescription" as CFString
        static let identifier = "AXIdentifier" as CFString
        static let value = "AXValue" as CFString
        static let children = "AXChildren" as CFString
        static let focusedWindow = "AXFocusedWindow" as CFString
        static let focusedElement = "AXFocusedUIElement" as CFString
        static let parent = "AXParent" as CFString
        static let document = "AXDocument" as CFString
        static let url = "AXURL" as CFString
        static let protectedContent = "AXProtectedContent" as CFString
    }

    enum AXReader {
        static func copyValue(_ element: AXUIElement, attribute: CFString) -> CFTypeRef? {
            var value: CFTypeRef?
            let result = AXAccess.copyAttributeValue(element, attribute, &value)
            guard result == .success else { return nil }
            return value
        }

        static func string(_ element: AXUIElement, attribute: CFString) -> String? {
            text(copyValue(element, attribute: attribute))
        }

        /// The text of a value already read.
        static func text(_ value: CFTypeRef?) -> String? {
            guard let value else { return nil }
            if let string = value as? String { return string }
            if let url = value as? URL { return url.absoluteString }
            if let number = value as? NSNumber { return number.stringValue }
            return nil
        }

        static func bool(_ element: AXUIElement, attribute: CFString) -> Bool? {
            guard let value = copyValue(element, attribute: attribute) else { return nil }
            if let number = value as? NSNumber { return number.boolValue }
            return nil
        }

        static func element(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
            guard let value = copyValue(element, attribute: attribute) else { return nil }
            guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }

        static func elements(_ element: AXUIElement, attribute: CFString = AXAttribute.children) -> [AXUIElement] {
            guard let value = copyValue(element, attribute: attribute) else { return [] }
            return value as? [AXUIElement] ?? []
        }

        static func focusedWindow(for application: AXUIElement) -> AXUIElement? {
            element(application, attribute: AXAttribute.focusedWindow)
        }

        /// True only when the application answers that it has neither a focused nor a main window.
        static func hasNoWindow(_ application: AXUIElement) -> Bool {
            [AXAttribute.focusedWindow, kAXMainWindowAttribute as CFString].allSatisfy { attribute in
                var value: CFTypeRef?
                return AXAccess.copyAttributeValue(application, attribute, &value) == .noValue
            }
        }

        static func focusedElement(for application: AXUIElement) -> AXUIElement? {
            element(application, attribute: AXAttribute.focusedElement)
        }

        /// `NSWorkspace.frontmostApplication` remains the underlying application
        /// while transient system surfaces such as Control Center own keyboard or
        /// accessibility focus. The system-wide AX focus is therefore the more
        /// accurate foreground owner when available. This is one bounded AX read;
        /// callers retain their workspace value as the failure fallback.
        static func focusedApplicationProcessIdentifier() -> pid_t? {
            let systemWide = AXAccess.systemWide()
            AXAccess.setMessagingTimeout(systemWide, 0.10)
            guard let application = element(
                systemWide,
                attribute: kAXFocusedApplicationAttribute as CFString
            ) else { return nil }
            var processIdentifier: pid_t = 0
            guard AXAccess.getPID(application, &processIdentifier) == .success,
                processIdentifier > 0
            else { return nil }
            return processIdentifier
        }

        static func element(at point: CGPoint) -> AXUIElement? {
            let systemWide = AXAccess.systemWide()
            var result: AXUIElement?
            let error = AXAccess.copyElementAtPosition(
                systemWide,
                Float(point.x),
                Float(point.y),
                &result
            )
            guard error == .success else { return nil }
            return result
        }

        /// Returns the closest actionable accessibility ancestor for a click. Web pages often
        /// report a static-text leaf at the pointer while the useful label and role live on its
        /// parent button or link. The original leaf is retained as a safe fallback.
        static func actionableElement(at point: CGPoint, maximumAncestorDepth: Int = 8) -> AXUIElement? {
            guard let leaf = element(at: point) else { return nil }
            var current: AXUIElement? = leaf
            var depth = 0
            while let element = current, depth <= maximumAncestorDepth {
                let role = string(element, attribute: AXAttribute.role) ?? ""
                if isActionableRole(role) { return element }
                current = self.element(element, attribute: AXAttribute.parent)
                depth += 1
            }
            return leaf
        }

        static func windowSnapshot(_ element: AXUIElement, config: RecorderConfig) -> WindowSnapshot {
            let title =
                config.captureWindowTitles
                ? StringSanitizer.clean(
                    string(element, attribute: AXAttribute.title), maxLength: config.maxStringLength)
                : nil

            return WindowSnapshot(
                title: title,
                role: StringSanitizer.clean(string(element, attribute: AXAttribute.role), maxLength: 128),
                subrole: StringSanitizer.clean(string(element, attribute: AXAttribute.subrole), maxLength: 128)
            )
        }

        static func elementSnapshot(_ element: AXUIElement, config: RecorderConfig) -> ElementSnapshot {
            let role = StringSanitizer.clean(string(element, attribute: AXAttribute.role), maxLength: 128)
            let subrole = StringSanitizer.clean(string(element, attribute: AXAttribute.subrole), maxLength: 128)
            let secure =
                bool(element, attribute: AXAttribute.protectedContent) == true
                || isSecure(role: role, subrole: subrole)

            guard config.captureElementLabels, !secure else {
                return ElementSnapshot(
                    role: role,
                    subrole: subrole,
                    title: nil,
                    label: nil,
                    identifier: nil,
                    isSecure: secure
                )
            }

            let title = StringSanitizer.clean(
                string(element, attribute: AXAttribute.title), maxLength: config.maxStringLength)
            let description =
                StringSanitizer.clean(
                    string(element, attribute: AXAttribute.description), maxLength: config.maxStringLength)
                ?? StringSanitizer.clean(
                    string(element, attribute: AXAttribute.roleDescription), maxLength: config.maxStringLength)
            let identifier = StringSanitizer.clean(string(element, attribute: AXAttribute.identifier), maxLength: 256)

            return ElementSnapshot(
                role: role,
                subrole: subrole,
                title: title,
                label: description,
                identifier: identifier,
                isSecure: secure
            )
        }

        /// Minimal secure-field check for the input fast path. It reads only fixed
        /// AX role/protection attributes and never reads the control value.
        static func isSecureElement(_ element: AXUIElement) -> Bool {
            let role = string(element, attribute: AXAttribute.role)
            let subrole = string(element, attribute: AXAttribute.subrole)
            return bool(element, attribute: AXAttribute.protectedContent) == true
                || isSecure(role: role, subrole: subrole)
        }

        static func browserChromeLabels(_ window: AXUIElement, limit: Int = 160) -> [String?] {
            var output: [String?] = []
            var queue: [AXUIElement] = [window]
            var index = 0
            var visited = 0

            while index < queue.count, visited < limit {
                let element = queue[index]
                index += 1
                visited += 1

                let role = string(element, attribute: AXAttribute.role)
                if role == "AXWebArea" {
                    continue
                }

                output.append(string(element, attribute: AXAttribute.title))
                output.append(string(element, attribute: AXAttribute.description))
                output.append(string(element, attribute: AXAttribute.roleDescription))
                output.append(string(element, attribute: AXAttribute.identifier))

                if queue.count < limit * 3 {
                    queue.append(contentsOf: elements(element))
                }
            }

            return output
        }

        /// Capability probe used for browsers and browser-like wrappers that are not in a
        /// maintained bundle list. It intentionally looks only for an accessibility web area;
        /// it does not depend on an application name such as Safari, Chrome, or any wrapper.
        static func containsWebArea(_ window: AXUIElement, maxNodes: Int = 220) -> Bool {
            webAreaPresence(window, maxNodes: maxNodes) == true
        }

        /// Where the page starts in the window (role, position and size only, never what the page says). The web area may be
        /// as long as its document: then the element that shows it gives the place.
        static func pageInset(_ window: AXUIElement, frame: CGRect, maxNodes: Int = 220) -> BlockingPageInset? {
            var queue: [(element: AXUIElement, parent: Int)] = [(window, -1)], index = 0
            while index < queue.count, index < maxNodes {
                let role = string(queue[index].element, attribute: AXAttribute.role)
                if role == "AXWebArea" {
                    var at = index
                    for _ in 0..<6 where at > 0 {
                        if let page = frameOf(queue[at].element), let inset = BlockingPageInset.measured(page: page, window: frame) { return inset }
                        at = queue[at].parent
                    }
                } else if role != "AXStaticText", queue.count < maxNodes * 2 {
                    queue.append(contentsOf: elements(queue[index].element).map { ($0, index) })
                }
                index += 1
            }
            return nil
        }
        private static func frameOf(_ element: AXUIElement) -> CGRect? {
            var position: CFTypeRef?, size: CFTypeRef?
            AXAccess.copyAttributeValue(element, kAXPositionAttribute as CFString, &position)
            AXAccess.copyAttributeValue(element, kAXSizeAttribute as CFString, &size)
            var point = CGPoint.zero, dimensions = CGSize.zero
            guard let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
                  AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &point),
                  AXValueGetValue(unsafeBitCast(size, to: AXValue.self), .cgSize, &dimensions) else { return nil }
            return CGRect(origin: point, size: dimensions)
        }

        /// Tri-state web area probe: `true` found, `false` proven absent (every role and child
        /// list read, whole tree walked), `nil` undetermined (an AX error, or the node or queue
        /// limit cut the walk). Only a proven absence may exempt a page (blocage-02).
        static func webAreaPresence(_ window: AXUIElement, maxNodes: Int = 220) -> Bool? {
            var queue: [AXUIElement] = [window]
            var index = 0
            var visited = 0
            var complete = true

            func proven(_ error: AXError) -> Bool {
                error == .success || error == .noValue || error == .attributeUnsupported
            }

            while index < queue.count {
                guard visited < maxNodes else { complete = false; break }
                let element = queue[index]
                index += 1
                visited += 1

                var roleValue: CFTypeRef?
                let roleError = AXAccess.copyAttributeValue(element, AXAttribute.role, &roleValue)
                if !proven(roleError) { complete = false }
                let role = roleError == .success ? (roleValue as? String ?? "") : ""
                if role == "AXWebArea" { return true }
                if role == "AXStaticText" { continue }

                var childrenValue: CFTypeRef?
                let childrenError = AXAccess.copyAttributeValue(element, AXAttribute.children, &childrenValue)
                if !proven(childrenError) { complete = false; continue }
                let children = childrenError == .success ? (childrenValue as? [AXUIElement] ?? []) : []
                if queue.count < maxNodes * 2 {
                    queue.append(contentsOf: children)
                } else if !children.isEmpty {
                    complete = false
                }
            }
            return complete ? false : nil
        }

        static func browserURL(
            from window: AXUIElement,
            addressFieldMarkers: [String],
            maxNodes: Int = 320
        ) -> String? {
            for attribute in [AXAttribute.document, AXAttribute.url] {
                if let direct = string(window, attribute: attribute), looksLikeURL(direct) {
                    return direct
                }
            }

            let normalizedMarkers = normalizedAddressMarkers(addressFieldMarkers)
            var queue: [AXUIElement] = [window]
            var index = 0
            var visited = 0

            while index < queue.count, visited < maxNodes {
                let element = queue[index]
                index += 1
                visited += 1

                let role = string(element, attribute: AXAttribute.role) ?? ""

                // Many browsers expose the actual page URL on AXWebArea rather than on the
                // top-level window. Inspect that node before deliberately avoiding the full
                // document subtree, where link AXURL values would be false positives.
                if role == "AXWebArea" || role == "AXDocument" {
                    for attribute in [AXAttribute.document, AXAttribute.url] {
                        if let candidate = string(element, attribute: attribute), looksLikeURL(candidate) {
                            return candidate
                        }
                    }
                    continue
                }
                if role == "AXStaticText" { continue }

                if isAddressField(element, role: role, normalizedMarkers: normalizedMarkers),
                    let candidate = string(element, attribute: AXAttribute.value),
                    looksLikeURL(candidate)
                {
                    return candidate
                }

                if queue.count < maxNodes * 2 {
                    queue.append(contentsOf: elements(element))
                }
            }

            return nil
        }

        /// Finds an address field without reading its value or any page URL.
        static func hasAddressField(in window: AXUIElement, addressFieldMarkers: [String], maxNodes: Int = 320) -> Bool {
            let normalizedMarkers = normalizedAddressMarkers(addressFieldMarkers)
            var queue: [AXUIElement] = [window]
            var index = 0
            while index < queue.count, index < maxNodes {
                let element = queue[index]
                index += 1
                let role = string(element, attribute: AXAttribute.role) ?? ""
                if role == "AXWebArea" || role == "AXDocument" || role == "AXStaticText" { continue }
                if isAddressField(element, role: role, normalizedMarkers: normalizedMarkers) { return true }
                if queue.count < maxNodes * 2 { queue.append(contentsOf: elements(element)) }
            }
            return false
        }

        private static let addressCapabilityMarkers = [
            "address", "url", "location", "omnibox", "search field", "website",
            "adresse", "ubicación", "indirizzo", "endereço", "網址", "アドレス", "주소",
        ]

        private static func normalizedAddressMarkers(_ markers: [String]) -> [String] {
            markers.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
        }

        private static func isAddressField(_ element: AXUIElement, role: String, normalizedMarkers: [String]) -> Bool {
            guard role == "AXTextField" || role == "AXComboBox" else { return false }
            let metadata = [
                string(element, attribute: AXAttribute.title),
                string(element, attribute: AXAttribute.description),
                string(element, attribute: AXAttribute.roleDescription),
                string(element, attribute: AXAttribute.identifier),
            ]
            .compactMap { $0 }
            .joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            return normalizedMarkers.contains { metadata.localizedCaseInsensitiveContains($0) }
                || addressCapabilityMarkers.contains { metadata.localizedCaseInsensitiveContains($0) }
        }

        private static func isActionableRole(_ role: String) -> Bool {
            [
                "AXButton", "AXLink", "AXMenuItem", "AXMenuButton", "AXPopUpButton",
                "AXCheckBox", "AXRadioButton", "AXTab", "AXCell", "AXRow",
                "AXDisclosureTriangle", "AXTextField", "AXTextArea", "AXComboBox", "AXSlider",
            ].contains(role)
        }

        private static func isSecure(role: String?, subrole: String?) -> Bool {
            let joined = [role, subrole]
                .compactMap { $0 }
                .joined(separator: " ")
                .lowercased()

            return joined.contains("securetextfield")
                || joined.contains("password")
                || joined.contains("secure text")
        }

        private static func looksLikeURL(_ value: String) -> Bool {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }

            let lower = trimmed.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("file://") {
                return true
            }
            if lower.hasPrefix("about:") || lower.hasPrefix("chrome:") || lower.hasPrefix("edge:")
                || lower.hasPrefix("brave:") || lower.hasPrefix("vivaldi:") || lower.hasPrefix("opera:")
            {
                return true
            }
            return trimmed.contains(".") && !trimmed.contains(" ")
        }
    }
#endif
