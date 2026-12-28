import SwiftUI

struct ExtractionSettingsSections: View {
    @Binding var preferences: ExtractionPreferences

    var body: some View {
        Section(localized("Extraction Output")) {
            Picker(localized("If a file already exists"), selection: $preferences.existingFileBehavior) {
                ForEach(ExistingFileBehavior.allCases) { behavior in
                    Text(behavior.displayName).tag(behavior)
                }
            }
            Toggle(localized("Create a subfolder for each source file"), isOn: $preferences.createSubfolderPerFile)
                .controlSize(.mini)
            Toggle(isOn: $preferences.wrapRawStreamsInPlayableContainer) {
                Text(localized("Wrap raw streams in playable containers (.m4a / .mp4)"))
                Text("AAC/ALAC → .m4a and H.264/HEVC → .mp4 without re-encoding. Other codecs stay unchanged.")
            }
            .controlSize(.mini)
        }

        Section {
            Picker(localized("Chapter Export Format"), selection: $preferences.chapterOutput) {
                Text("XML").tag(ChapterOutput.export(.xml))
                Text("FFmpeg ffmetadata").tag(ChapterOutput.export(.ffmetadata))
                Text("YouTube Timestamps").tag(ChapterOutput.export(.youtubeTimestamps))
                Text("Podcasting 2.0 JSON").tag(ChapterOutput.export(.podcastJSON))
                Text("CUE Sheet").tag(ChapterOutput.export(.cue))
                Text("OGM Simple (.txt)").tag(ChapterOutput.ogmSimple)
            }
            Picker(localized("Text Subtitle Conversion"), selection: $preferences.subtitleConversionFormat) {
                Text("Original").tag(SubtitleConversionFormat.original)
                Text("SRT").tag(SubtitleConversionFormat.srt)
                Text("WebVTT").tag(SubtitleConversionFormat.webVTT)
            }
        } header: {
            Text(localized("Chapters & Subtitles"))
        } footer: {
            Text("Bitmap subtitles (PGS and VobSub) are never converted.")
        }

        Section(localized("Fonts & Attachments")) {
            Toggle(localized("Save attachments in a Fonts subfolder"), isOn: $preferences.extractAttachmentsToFontsFolder)
            Toggle(isOn: $preferences.deduplicateBatchFonts) {
                Text(localized("Deduplicate fonts across batch (SHA-256)"))
                Text("Saves one copy of each font in a shared Fonts/ folder.")
            }
            Toggle(localized("Check for missing ASS fonts"), isOn: $preferences.checkMissingASSFonts)
        }
        .controlSize(.mini)
    }
}

// The runner uses the legacy chapter format only when no conversion is requested.
enum ChapterOutput: Hashable {
    case export(ChapterExportFormat)
    case ogmSimple
}

extension ExtractionPreferences {
    var chapterOutput: ChapterOutput {
        get {
            chapterExportFormat == .xml && chapterFormat == .ogmSimple ? .ogmSimple : .export(chapterExportFormat)
        }
        set {
            switch newValue {
            case .export(let format):
                chapterExportFormat = format
                if format == .xml { chapterFormat = .xml }
            case .ogmSimple:
                chapterExportFormat = .xml
                chapterFormat = .ogmSimple
            }
        }
    }
}
