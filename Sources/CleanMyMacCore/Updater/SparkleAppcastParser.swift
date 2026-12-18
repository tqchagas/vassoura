import Foundation

public struct SparkleAppcastEntry: Sendable, Hashable {
    public let title: String?
    public let buildVersion: String
    public let shortVersion: String
    public let downloadURL: URL
    public let minimumSystemVersion: String?
    public let os: String?
    public let releaseNotes: String?
    public let releaseNotesURL: URL?

    public init(
        title: String?,
        buildVersion: String,
        shortVersion: String,
        downloadURL: URL,
        minimumSystemVersion: String?,
        os: String?,
        releaseNotes: String?,
        releaseNotesURL: URL?
    ) {
        self.title = title
        self.buildVersion = buildVersion
        self.shortVersion = shortVersion
        self.downloadURL = downloadURL
        self.minimumSystemVersion = minimumSystemVersion
        self.os = os
        self.releaseNotes = releaseNotes
        self.releaseNotesURL = releaseNotesURL
    }
}

/// Pure XMLParser implementation supporting both Sparkle 1 `<enclosure>` attributes
/// and Sparkle 2 `<item>` child elements.
public enum SparkleAppcastParser {
    public static func parse(data: Data) -> [SparkleAppcastEntry] {
        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.parse()
        return delegate.entries
    }

    public static func latestCompatible(
        from entries: [SparkleAppcastEntry],
        currentOSVersion: String = currentMacOSVersionString()
    ) -> SparkleAppcastEntry? {
        let compatible = entries.filter { entry in
            if let os = entry.os?.lowercased(), !os.isEmpty, os != "macos" && os != "osx" {
                return false
            }
            if let minOS = entry.minimumSystemVersion, !minOS.isEmpty {
                return VersionComparator.meetsMinimum(currentOSVersion, minimum: minOS)
            }
            return true
        }

        return compatible.max { a, b in
            let buildCmp = VersionComparator.compare(a.buildVersion, b.buildVersion)
            if buildCmp != .orderedSame {
                return buildCmp == .orderedAscending
            }
            return VersionComparator.compare(a.shortVersion, b.shortVersion) == .orderedAscending
        }
    }

    public static func currentMacOSVersionString() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
}

private final class ParserDelegate: NSObject, XMLParserDelegate {
    var entries: [SparkleAppcastEntry] = []

    private var insideItem = false
    private var currentElement = ""
    private var textBuffer = ""

    private var title: String?
    private var buildVersion: String?
    private var shortVersion: String?
    private var minSystemVersion: String?
    private var enclosureURL: URL?
    private var enclosureOS: String?
    private var descriptionHTML: String?
    private var releaseNotesLink: URL?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let lower = elementName.lowercased()
        currentElement = lower
        textBuffer = ""

        if lower == "item" {
            insideItem = true
            title = nil
            buildVersion = nil
            shortVersion = nil
            minSystemVersion = nil
            enclosureURL = nil
            enclosureOS = nil
            descriptionHTML = nil
            releaseNotesLink = nil
            return
        }

        guard insideItem else { return }

        if lower == "enclosure" {
            if let urlStr = attributeDict["url"], let url = URL(string: urlStr) {
                enclosureURL = url
            }
            if let v = attributeDict["sparkle:version"], !v.isEmpty {
                buildVersion = v
            }
            if let sv = attributeDict["sparkle:shortVersionString"], !sv.isEmpty {
                shortVersion = sv
            }
            if let os = attributeDict["sparkle:os"], !os.isEmpty {
                enclosureOS = os
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if insideItem {
            textBuffer.append(string)
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if insideItem, let str = String(data: CDATABlock, encoding: .utf8) {
            textBuffer.append(str)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard insideItem else { return }
        let lower = elementName.lowercased()
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        switch lower {
        case "title":
            if !trimmed.isEmpty { title = trimmed }
        case "sparkle:version":
            if !trimmed.isEmpty { buildVersion = trimmed }
        case "sparkle:shortversionstring":
            if !trimmed.isEmpty { shortVersion = trimmed }
        case "sparkle:minimumsystemversion":
            if !trimmed.isEmpty { minSystemVersion = trimmed }
        case "sparkle:releasenoteslink":
            if let url = URL(string: trimmed) { releaseNotesLink = url }
        case "description":
            if !trimmed.isEmpty { descriptionHTML = stripHTMLTags(trimmed) }
        case "item":
            if let url = enclosureURL {
                let effectiveShort = shortVersion ?? buildVersion ?? title ?? ""
                let effectiveBuild = buildVersion ?? shortVersion ?? ""
                if !effectiveShort.isEmpty || !effectiveBuild.isEmpty {
                    entries.append(
                        SparkleAppcastEntry(
                            title: title,
                            buildVersion: effectiveBuild,
                            shortVersion: effectiveShort,
                            downloadURL: url,
                            minimumSystemVersion: minSystemVersion,
                            os: enclosureOS,
                            releaseNotes: descriptionHTML,
                            releaseNotesURL: releaseNotesLink
                        )
                    )
                }
            }
            insideItem = false
        default:
            break
        }
    }

    private func stripHTMLTags(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
