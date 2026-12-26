# ASS / SSA Font Usage & Missing-Font Analysis Reference

Clean-room behavior specification for `ASSFontAnalyzer`, distilled from the SubStation Alpha v4 / v4+ script format and Apple CoreText read-only descriptor APIs. MIT-compatible; contains no copied third-party code.

## 1. Encoding & Line Normalization

1. Decode input bytes with BOM awareness:
   - UTF-8 with BOM (`EF BB BF`): decode as UTF-8 and strip the leading U+FEFF scalar.
   - UTF-16 LE (`FF FE`): decode as UTF-16 little-endian and strip the leading U+FEFF scalar.
   - UTF-16 BE (`FE FF`): decode as UTF-16 big-endian and strip the leading U+FEFF scalar.
   - Otherwise decode as UTF-8 (stripping any leading U+FEFF), falling back to Windows-1252 / lossy UTF-8 only when raw bytes are not valid UTF-8.
2. Normalize line endings: convert `\r\n` and standalone `\r` to `\n`.

## 2. Section & Style Table Parsing (`[V4+ Styles]` / `[V4 Styles]`)

1. Track the active section whenever a trimmed line begins with `[` and ends with `]` (matched case-insensitively: `[v4+ styles]`, `[v4 styles]`, `[events]`).
2. Inside `[V4+ Styles]` or `[V4 Styles]`:
   - Parse the `Format:` line (case-insensitive prefix) by splitting on `,`, trimming each field name, and lowercasing to locate the `name` and `fontname` column indices (plus optional `bold` and `italic` columns when present).
   - For each `Style:` line (case-insensitive prefix), split the payload after `Style:` on `,` into at most `formatFieldCount` fields.
   - Normalize the style key by trimming whitespace and lowercasing (`Name`).
   - Normalize the font family by trimming whitespace and stripping any leading `@` vertical-writing prefix (`@MS Gothic` → `MS Gothic`).
   - Record `styles[normalizedStyleName] = normalizedFontname` whenever both are non-empty.

## 3. Event Parsing (`[Events]`)

1. Inside `[Events]`:
   - Parse the `Format:` line (case-insensitive prefix) to locate the `style` and `text` column indices (defaulting to standard ASS positions `style = 3`, `text = 9` over 10 columns if omitted).
   - Process `Dialogue:` lines only (case-insensitive prefix). Ignore `Comment:`, `Picture:`, `Sound:`, `Movie:`, and `Command:` lines completely.
   - Split the payload after `Dialogue:` on `,` into at most `formatFieldCount` fields so commas inside the final `Text` column remain intact.

## 4. Override Block & Vector Drawing-Mode Walking

For each `Dialogue:` line:

1. Resolve the line's base style font:
   - Trim `Style` and strip an optional leading `*` marker (`*Default` → `Default`).
   - Look up `styles[lowercasedStyle]`; if missing, fall back to `styles["default"]` when defined, else empty string.
2. Initialize `activeFont = baseFont` and `drawingMode = 0`.
3. Scan `Text` left to right, separating `{...}` override blocks (only when a matching closing `}` exists) from plain text runs:
   - **Inside `{...}`:**
     - Split the block interior on `\` (`omittingEmptySubsequences: false`) and discard the substring before the first `\` (inline comments such as `{comment text}` are not override tags).
     - For each tag segment after `\`, strip any unmatched trailing `)` introduced by enclosing transform tags such as `\t(0,500,\fnImpact)` while preserving balanced parentheses in font names (e.g., `MyFont (Pro)`):
       - `\fn<name>`: trim `<name>` and strip any leading `@`. If non-empty, set `activeFont = <name>`; if empty (bare `\fn`), reset `activeFont = baseFont`.
       - `\r` or `\r<StyleName>`: trim `<StyleName>` and strip optional leading `*`. If empty, reset `activeFont = baseFont`; otherwise set `activeFont = styles[lowercasedStyleName] ?? baseFont`.
       - `\p<n>`: accept only bare `\p` (resets `drawingMode = 0`) or `p` followed strictly by an integer (never matching `\pos(...)` or `\pbo...`). Set `drawingMode = max(n, 0)`: `n > 0` enters vector drawing mode where subsequent text consists of drawing commands rather than rendered glyphs; `n == 0` exits drawing mode.
   - **Outside `{...}`:**
     - Remove ASS layout escapes `\N`, `\n`, and `\h`, then trim whitespace and newlines.
     - If any visible character remains while `drawingMode == 0` and `activeFont` is non-empty, record `activeFont` as used (deduplicating case-insensitively while preserving display casing).
4. Return all recorded font family names sorted deterministically (case-insensitive ascending with exact tiebreaker).

## 5. Attachment Font Name Resolution & Missing-Font Comparison

1. Supported font attachment extensions: `.ttf`, `.otf`, `.ttc`, `.otc`, `.woff`, `.woff2` (plus font MIME types such as `font/*`, `application/x-truetype-font`, `application/vnd.ms-opentype`, `application/font-sfnt`, `application/font-woff*`).
2. For each extracted or deduplicated font file on disk, read its raw bytes and inspect font descriptors strictly in-memory via Apple CoreText's read-only `CTFontManagerCreateFontDescriptorsFromData(_:)` API — never register or install fonts system-wide.
3. From each returned `CTFontDescriptor`, collect:
   - Family name (`kCTFontFamilyNameAttribute`)
   - Display name (`kCTFontDisplayNameAttribute`)
   - PostScript name (`kCTFontNameAttribute`)
4. When a file cannot be parsed as a CoreText font binary (for example, synthetic fixtures or WOFF containers) or for unextracted MKV metadata attachments, fall back to the attachment's normalized filename stem (stripping font extension, leading `@`, trailing ` (N)` copy suffix, and adding an underscore-to-space variant).
5. Compare used ASS font families against the available font set after normalizing both sides (trimmed, leading `@` stripped, lowercased) and return deterministically sorted, deduplicated missing font family names.
