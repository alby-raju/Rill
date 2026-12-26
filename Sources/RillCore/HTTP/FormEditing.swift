import Foundation

extension RequestDraft {
    /// A legacy or imported request can contain two independent form alternatives.
    /// Never overwrite one of those implicitly. Once paired, the two editors
    /// share text rows by identity and keep file parts in the multipart variant.
    public func hasIndependentForm(for next: RequestBodyMode) -> Bool {
        guard let formFields, let multipartParts,
            (next == .form || next == .multipart), bodyMode != next
        else { return false }
        let rows = multipartParts.filter { $0.kind != .file }
        guard !formFields.isEmpty, !rows.isEmpty else { return false }
        return !Self.correspond(formFields, rows)
    }

    private static func correspond(_ fields: [Field], _ parts: [MultipartPart]) -> Bool {
        let text = parts.filter { $0.kind != .file }
        return text.count == fields.count
            && zip(fields, text).allSatisfy { field, part in
                field.name == part.name && field.value == part.value
                    && field.enabled == part.enabled && field.fileTextName == part.fileTextName
            }
    }

    private func textRows(_ parts: [MultipartPart]) -> [Field] {
        let masks = Set((formFields ?? []).filter { $0.isMasked == true }.map(\.id))
        return parts.compactMap { part in
            guard part.kind != .file else { return nil }
            var field = Field(name: part.name, value: part.value)
            field.id = part.id
            field.enabled = part.enabled
            field.fileTextName = part.fileTextName
            if masks.contains(part.id) { field.isMasked = true }
            return field
        }
    }

    private func parts(for fields: [Field]) -> [MultipartPart] {
        let previous = multipartParts ?? []
        let original = Dictionary(
            previous.filter { $0.kind != .file }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        let oldText = previous.filter { $0.kind != .file }
        let same = Self.correspond(fields, previous)
        let fileIDs = Set(previous.filter { $0.kind == .file }.map(\.id))
        var rows = fields.enumerated().map { index, field in
            var part = original[field.id] ?? (same ? oldText[index] : MultipartPart())
            part.id = fileIDs.contains(field.id) ? UUID() : field.id
            part.enabled = field.enabled
            part.name = field.name
            part.value = field.value
            part.fileTextName = field.fileTextName
            return part
        }.makeIterator()
        var result = [MultipartPart]()
        for part in previous {
            if part.kind == .file {
                result.append(part)
            } else if let row = rows.next() {
                result.append(row)
            }
        }
        result.append(contentsOf: rows)
        return result
    }

    public mutating func editForm(_ fields: [Field]) {
        if let multipartParts, Self.correspond(formFields ?? [], multipartParts) {
            self.multipartParts = parts(for: fields)
        }
        formFields = fields
    }

    public mutating func editMultipart(_ parts: [MultipartPart]) {
        if let formFields, Self.correspond(formFields, multipartParts ?? []) {
            self.formFields = textRows(parts)
        }
        multipartParts = parts
    }

    public mutating func selectBody(_ next: RequestBodyMode, replaceAlternative: Bool = false) {
        guard bodyMode != next else { return }
        if bodyMode == .text || next == .text { hasTextAlternative = true }
        if next == .binary && binaryContentType == nil {
            binaryContentType = "application/octet-stream"
        } else if bodyMode == .binary && binaryContentType == nil {
            binaryContentType = contentType
            if body.isEmpty && hasTextAlternative != true { contentType = "application/json" }
        }
        if replaceAlternative || !hasIndependentForm(for: next) {
            if next == .multipart, let fields = formFields,
                !fields.isEmpty || replaceAlternative
            {
                multipartParts = parts(for: fields)
            } else if next == .form, let parts = multipartParts,
                parts.contains(where: { $0.kind != .file }) || replaceAlternative
            {
                formFields = textRows(parts)
            }
        }
        bodyMode = next
    }
}
