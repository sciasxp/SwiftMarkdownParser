/// Character references (CommonMark 0.30 section 2.5): the one place that
/// recognizes and decodes them. Code and math never ask.
enum CharacterReference {
    /// The text each named reference stands for, by name without "&" and ";".
    static let names: [String: String] = Dictionary(
        uniqueKeysWithValues: nameTable.split(whereSeparator: \.isWhitespace).map { entry in
            let parts = entry.split(separator: ":")
            let scalars = parts[1].split(separator: ",")
                .compactMap { UInt32($0, radix: 16).flatMap(Unicode.Scalar.init) }
            return (String(parts[0]), String(String.UnicodeScalarView(scalars)))
        }
    )

    /// The reference starting at `start`: the text it stands for and how many
    /// characters it covers, or `nil` when no valid reference starts there.
    static func match(in characters: [Character], at start: Int) -> (value: String, length: Int)? {
        // The longest name has 31 letters, so ";" is at most 32 characters after "&"
        guard characters[start] == "&",
              let end = characters[start..<min(start + 33, characters.count)].firstIndex(of: ";") else { return nil }
        let body = characters[(start + 1)..<end]
        guard let value = body.first == "#" ? numeric(body.dropFirst()) : names[String(body)] else { return nil }
        return (value, end - start + 1)
    }

    /// `text` with its references decoded. A backslash keeps the character
    /// after it, so an escaped "&" starts none.
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let characters = Array(text)
        var decoded = ""
        var position = 0
        while position < characters.count {
            if let reference = match(in: characters, at: position) {
                decoded += reference.value
                position += reference.length
            } else {
                let end = min(position + (characters[position] == "\\" ? 2 : 1), characters.count)
                decoded += String(characters[position..<end])
                position = end
            }
        }
        return decoded
    }

    /// The character of the digits after "&#": 1 to 7 decimal ones, or "x" and
    /// 1 to 6 hexadecimal ones.
    private static func numeric(_ digits: ArraySlice<Character>) -> String? {
        let isHexadecimal = digits.first == "x" || digits.first == "X"
        let digits = isHexadecimal ? digits.dropFirst() : digits
        guard digits.count <= (isHexadecimal ? 6 : 7),
              digits.allSatisfy({ $0.isASCII && (isHexadecimal ? $0.isHexDigit : $0.isNumber) }),
              let value = UInt32(String(digits), radix: isHexadecimal ? 16 : 10) else { return nil }
        // U+0000, surrogates, and values above U+10FFFF are replaced
        let scalar = value == 0 ? nil : Unicode.Scalar(value)
        return String(Character(scalar ?? "\u{FFFD}"))
    }
}
