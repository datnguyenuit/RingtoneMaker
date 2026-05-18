//
//  RingtoneLocalization.swift
//  RingtoneMaker
//
//  Created by Codex on 1/5/26.
//

import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case vietnamese = "vi"
    case english = "en"
    case chineseSimplified = "zh-Hans"
    case spanish = "es"
    case hindi = "hi"
    case arabic = "ar"
    case french = "fr"
    case german = "de"
    case japanese = "ja"
    case korean = "ko"
    case portuguese = "pt"
    case russian = "ru"
    case indonesian = "id"
    case thai = "th"
    case italian = "it"
    case turkish = "tr"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .vietnamese: return "Tiếng Việt"
        case .english: return "English"
        case .chineseSimplified: return "中文"
        case .spanish: return "Español"
        case .hindi: return "हिन्दी"
        case .arabic: return "العربية"
        case .french: return "Français"
        case .german: return "Deutsch"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .portuguese: return "Português"
        case .russian: return "Русский"
        case .indonesian: return "Indonesia"
        case .thai: return "ไทย"
        case .italian: return "Italiano"
        case .turkish: return "Türkçe"
        }
    }

    static func resolve(_ code: String) -> AppLanguage {
        AppLanguage(rawValue: code) ?? .vietnamese
    }

    func text(_ key: String) -> String {
        AppLocalization.text(key, language: self)
    }

    func text(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: rawValue), arguments: arguments)
    }
}

enum AppLocalization {
    static func text(_ key: String, language: AppLanguage) -> String {
        table[language]?[key] ?? table[.english]?[key] ?? table[.vietnamese]?[key] ?? key
    }

    private static let englishBase: [String: String] = [
        "saved.banner": "The ringtone draft has been saved.",
        "app.title": "Ringtone Studio",
        "settings.title": "Settings",
        "settings.language": "Language",
        "settings.app.info": "App Info",
        "settings.version": "Version %@",
        "done": "Done",
        "no.song": "No song selected",
        "no.song.long": "No Song Selected",
        "choose.song.prompt": "Choose a song, then press play to preview the visualizer.",
        "selected.song": "Song selected",
        "selected.ready": "Ready to preview",
        "selected.ready.detail": "Press Play Review to listen and review the visualizer.",
        "selected.duration": "Song selected • %d seconds",
        "current.project": "Current Project",
        "action.trim": "Cut",
        "action.customize": "Customize",
        "action.customize.subtitle": "Style, background, avatar",
        "action.export": "Export",
        "trim.editor.title": "Cut Segment",
        "customize.editor.title": "Customize",
        "export.editor.title": "Export",
        "history.title": "History",
        "history.recent": "Recent History",
        "history.viewAll": "View all",
        "history.count": "%d items",
        "history.empty": "No local history yet.",
        "history.clear": "Clear history",
        "history.kind.import": "Imported",
        "history.kind.audio": "Audio exported",
        "history.kind.video": "Video exported",
        "import.prompt": "Choose a song, audio, or sheet image",
        "play.review": "Play Review",
        "stop.preview": "Pause Review",
        "preview.loading": "Preparing...",
        "preview.cut": "Preview Selected Part",
        "background": "Background",
        "avatar": "Avatar",
        "import.file": "Import File",
        "browse.files": "Browse Files",
        "choose.video.audio.photos": "Use Audio from Photos Video",
        "choose.sheet.photos": "Choose Sheet from Photos",
        "import.help": "Choose audio, MIDI, sheet images, or a video from Photos. Video imports keep audio only.",
        "choose.input.type": "Choose Input Type",
        "trim.full.midi": "Full Song",
        "trim.full.song": "Full Song",
        "trim.segment": "Custom Cut",
        "trim.full.badge": "Full song",
        "seconds": "%d seconds",
        "midi.full.help": "Preview and export the full song with a smooth start.",
        "full.song.help": "Preview and export the whole song without trimming.",
        "trim.help": "Drag the handles to choose any length you want.",
        "trim.use.full": "Use full song",
        "trim.use.full.help": "Turn this off if you want to choose a custom part.",
        "intro.label": "Intro",
        "intro.toggle.title": "Add Intro",
        "intro.timing.title": "Intro Timing",
        "intro.auto.help": "The app automatically cuts the intro to fit the first note.",
        "intro.manual.help": "Adjust the intro length, then preview until the transition feels natural.",
        "intro.disabled.help": "Intro is off. Preview and export will use only the selected song part.",
        "intro.manual.toggle": "Adjust intro manually",
        "intro.manual.toggle.help": "Turn on if you want to choose the intro length yourself.",
        "intro.length": "Intro length",
        "intro.preview": "Preview Intro + Selection",
        "song.label": "Song",
        "selected.segment": "Selected part",
        "trim.drag.help": "Drag the handles to choose the part that will play after the intro.",
        "waveform.energy": "Energy",
        "trim.full.description": "From %@",
        "trim.full.only.description": "Full song",
        "trim.range.description": "%@ from %@",
        "start": "Start",
        "midi.duration": "Song is about %d seconds. The app will use the full song.",
        "full.duration": "Song is about %@. Full-song mode is on.",
        "file.duration": "File is about %@. Current segment: %@.",
        "choose.style": "Choose Style",
        "remix": "Remix",
        "remix.midi.help": "Remix keeps the main melody on the lead instrument, then adds bass, pad, or phrase accents with more space.",
        "remix.unavailable": "Remix presets are available for songs and sheet music. Audio files keep the current render.",
        "export.title": "Export / Share / Save",
        "format": "Format",
        "create.video": "Create MP4 Video",
        "video.export.loading": "Creating video...",
        "export.audio.loading": "Exporting audio...",
        "share.exported": "Share Exported File",
        "save.draft": "Save Draft",
        "output": "Output: %@",
        "exported": "Exported: %@",
        "video.settings": "Video Settings",
        "visual.media": "Background & Avatar",
        "visual.media.help": "Choose media for the video preview. The buttons will show the selected background and avatar.",
        "avatar.rotate": "Rotate Avatar",
        "avatar.rotate.help": "Spin the center avatar while the music plays.",
        "video.overlay.tint": "Video Overlay",
        "overlay.none": "No Tint",
        "overlay.softDark": "Soft Dark",
        "overlay.neonPink": "Neon Pink",
        "overlay.cyanBlue": "Cyan Blue",
        "overlay.sunset": "Sunset",
        "overlay.deepViolet": "Deep Violet",
        "visualizer.styles": "Visualizer Styles",
        "aspect.ratio": "Aspect Ratio",
        "quality": "Quality",
        "compression.quality": "Compression Quality",
        "video.help": "Video uses the rendered audio, image/video backgrounds, avatar, and selected visualizer style.",
        "wave.review": "Wave Review",
        "close": "Close",
        "default.wave": "Default wave preset",
        "visualizer.circularBars": "Circular Bars",
        "visualizer.horizontalBars": "Horizontal Bars",
        "visualizer.linearStroke": "Linear Stroke",
        "visualizer.concentricRings": "Concentric Rings",
        "visualizer.blob": "Blob",
        "visualizer.mirrorBars": "Mirror Bars",
        "visualizer.neonTunnel": "Neon Tunnel",
        "visualizer.particleOrbit": "Particle Orbit",
        "visualizer.spectrumGrid": "Spectrum Grid",
        "visualizer.ribbonWave": "Ribbon Wave",
        "visualizer.colors": "Color Palettes",
        "palette.iconNeon": "Icon Neon",
        "palette.aurora": "Aurora",
        "palette.candy": "Candy",
        "palette.ocean": "Ocean",
        "palette.sunset": "Sunset",
        "palette.monoGlow": "Mono Glow",
        "pause.review": "Pause Review",
        "play.review.short": "Play Review",
        "preview": "Preview",
        "render.pending": "Render pending",
        "play.full.file": "Play Full File",
        "preview.playing": "Playing the selected preview.",
        "preview.ready": "Preview is ready to play.",
        "preview.unavailable": "Preview supports imported audio, MIDI, or sheet music.",
        "export.action": "Export %@",
        "input.midi.subtitle": "Turn notes into a clean, clear melody.",
        "input.audio.subtitle": "Turn audio into a soft ringtone version.",
        "input.sheet.subtitle": "Build a ringtone from sheet music and the main motif.",
        "input.midi.name": "MIDI",
        "input.audio.name": "Audio",
        "input.sheet.name": "Sheet",
        "style.organic.name": "Organic",
        "style.classic.name": "Classic",
        "style.cute.name": "Cute",
        "style.chill.name": "Chill",
        "style.fast.name": "Fast",
        "style.organic.desc": "Keep the song as natural as possible with minimal changes.",
        "style.classic.desc": "Clean, balanced, easy to use every day.",
        "style.cute.desc": "Brighter and more playful for a personal ringtone.",
        "style.chill.desc": "Soft, spacious, relaxed, and gentle.",
        "style.fast.desc": "Higher tempo, sharper attack, more catchy.",
        "style.accent.natural": "Natural",
        "style.accent.amber": "Amber",
        "style.accent.peach": "Peach",
        "style.accent.teal": "Teal",
        "style.accent.coral": "Coral",
        "remix.none.desc": "Keep the original MIDI as clear as possible.",
        "remix.none.name": "None",
        "remix.softBand.name": "Soft Band",
        "remix.sparkle.name": "Sparkle",
        "remix.cinematic.name": "Cinematic",
        "preview.title.clean": "%@ Tone",
        "preview.title.remix": "%@ Tone + %@",
        "remix.softBand.desc": "Add gentle bass on bar starts and a warm chord pad.",
        "remix.sparkle.desc": "Add small bell replies near phrase endings, not every note.",
        "remix.cinematic.desc": "Add round bass, warm pad, and soft strings under the melody.",
        "export.mp3.helper": "Common sharing format, easy to use outside iPhone.",
        "export.m4r.helper": "Ready for iPhone ringtone use.",
        "export.needImport": "Import Audio or MIDI before exporting.",
        "export.audio.m4r": "The selected audio segment will export as M4R for ringtone use.",
        "export.midi.m4r": "MIDI will render to audio, then export as M4R.",
        "export.sheet.m4r": "Sheet music will be read, rendered to audio, then exported as M4R.",
        "export.audio.mp3": "The selected audio segment will export as MP3 for easy sharing.",
        "export.midi.mp3": "MIDI will render to audio, then export as MP3.",
        "export.sheet.mp3": "Sheet music will be read, rendered to audio, then exported as MP3.",
        "status.noImport": "No file imported.",
        "status.importing": "Importing and preparing...",
        "status.audioImported": "Audio imported and ready to preview/export.",
        "status.midiImported": "MIDI imported and ready to preview/export full song.",
        "status.sheetMelody": "Read sheet and built melody from %d notes.",
        "status.sheetChords": "Could not detect clear note heads, using progression from %d chords.",
        "status.previewAudio": "Previewing audio segment %@.",
        "status.previewMidi": "Previewing song %@.",
        "status.previewSheet": "Previewing sheet segment %@.",
        "status.previewCut": "Previewing selected part %@.",
        "status.previewPreparing": "Preparing preview...",
        "status.previewFailed": "Preview could not start.",
        "status.exportingM4R": "Exporting M4R ringtone...",
        "status.encodingMP3": "Encoding MP3...",
        "status.exportDone": "Export finished. You can share the ringtone file now.",
        "status.renderVideoAudio": "Rendering audio for video...",
        "status.renderVideo": "Building visualizer video...",
        "status.videoDone": "Video created. You can share the MP4 now.",
        "status.savingVideoToPhotos": "Saving video to Photos...",
        "status.videoSavedToPhotos": "Video saved to Photos. You can share the MP4 too.",
        "status.fullPreview": "Playing the full audio file.",
        "status.fullPreviewFailed": "Full-file preview could not start.",
        "status.previewStopped": "Preview stopped.",
        "status.previewFinished": "Preview finished.",
        "error.previewSourceRequired": "Preview needs an imported Audio, MIDI, or Sheet source.",
        "error.previewAudio": "Could not play audio preview: %@",
        "error.previewMIDI": "Could not play MIDI preview: %@",
        "error.previewSheet": "Could not preview sheet: %@",
        "error.fullFileAudioOnly": "Play Full File currently supports Audio only.",
        "error.fullFileAudioFailed": "Could not play the full audio file: %@",
        "error.exportSourceRequired": "Export needs an imported Audio or MIDI file.",
        "error.exportFailed": "Export failed: %@",
        "error.videoSourceRequired": "Video creation needs an imported Audio, MIDI, or Sheet source.",
        "error.videoFailed": "Video creation failed: %@",
        "error.saveVideoToPhotos": "Video was created, but could not be saved to Photos: %@",
        "error.photoData": "Could not read image data from Photos.",
        "error.videoHasNoAudio": "The selected video does not contain an audio track.",
        "error.videoAudioExportFailed": "Could not extract audio from the selected video.",
        "engine.cannotCreateExporter": "Could not create an audio export session.",
        "engine.cannotCreatePCMBuffer": "Could not create an audio buffer for render/export.",
        "engine.invalidImportedDuration": "Could not read a valid duration from the selected file.",
        "engine.invalidAISheet": "AI sheet JSON is invalid. %@",
        "engine.incompatibleAudioFormats": "Could not join intro and MIDI because the rendered audio formats are incompatible.",
        "engine.manualRenderingFailed": "Rendering MIDI to audio failed.",
        "engine.midiAnalysisFailed": "Could not analyze MIDI notes for intro transition. Error code %@.",
        "engine.missingSoundBank": "Could not find a sound bank on this system.",
        "engine.mp3EncodingFailed": "MP3 encoder failed with code %@.",
        "engine.previewPlaybackFailed": "Preview engine did not start playing audio.",
        "engine.unsupportedSheetImage": "Sheet currently supports clear JPG/PNG images. PDF support will be added later.",
        "engine.unsupportedMP3Format": "Could not create a compatible MP3 format.",
        "engine.videoEncodingFailed": "Could not create the visualizer video.",
        "engine.photoLibraryDenied": "Photos permission was not granted."
    ]

    private static let table: [AppLanguage: [String: String]] = [
        .vietnamese: [
            "saved.banner": "Bản nhạc chuông đã được lưu vào draft hiện tại.",
            "app.title": "Xưởng Nhạc Chuông",
            "settings.title": "Cài Đặt",
            "settings.language": "Ngôn ngữ",
            "settings.app.info": "Thông tin ứng dụng",
            "settings.version": "Phiên bản %@",
            "done": "Xong",
            "no.song": "Chưa chọn bài hát",
            "no.song.long": "Không Có Bài Hát Nào Được Chọn",
            "choose.song.prompt": "Chọn bài hát rồi bấm phát để xem sóng.",
            "selected.song": "Đã chọn bài hát",
            "selected.ready": "Sẵn sàng nghe thử",
            "selected.ready.detail": "Bấm Phát review để nghe và xem sóng nhạc.",
            "selected.duration": "Đã chọn bài hát • %d giây",
            "current.project": "Bài hiện tại",
            "action.trim": "Cắt đoạn",
            "action.customize": "Tuỳ chỉnh",
            "action.customize.subtitle": "Style, nền, avatar",
            "action.export": "Xuất",
            "trim.editor.title": "Cắt đoạn",
            "customize.editor.title": "Tuỳ chỉnh",
            "export.editor.title": "Xuất",
            "history.title": "Lịch sử",
            "history.recent": "Lịch sử gần đây",
            "history.viewAll": "Xem tất cả",
            "history.count": "%d mục",
            "history.empty": "Chưa có lịch sử local.",
            "history.clear": "Xoá lịch sử",
            "history.kind.import": "Đã nhập",
            "history.kind.audio": "Đã xuất âm thanh",
            "history.kind.video": "Đã xuất video",
            "import.prompt": "Chọn bài hát, âm thanh hoặc ảnh bản nhạc",
            "play.review": "Phát review",
            "stop.preview": "Tạm dừng review",
            "preview.loading": "Đang chuẩn bị...",
            "preview.cut": "Nghe đoạn cắt",
            "background": "Nền ảnh/video",
            "avatar": "Ảnh đại diện",
            "import.file": "Nhập tệp",
            "browse.files": "Chọn tệp",
            "choose.video.audio.photos": "Lấy âm thanh từ video",
            "choose.sheet.photos": "Chọn bản nhạc từ ảnh",
            "import.help": "Chọn âm thanh, bài hát, ảnh bản nhạc hoặc video từ Ảnh. Nếu chọn video, app chỉ lấy phần âm thanh.",
            "choose.input.type": "Chọn loại đầu vào",
            "trim.full.midi": "Toàn bộ bài hát",
            "trim.full.song": "Toàn bộ bài hát",
            "trim.segment": "Cắt đoạn tuỳ chọn",
            "trim.full.badge": "Full bài",
            "seconds": "%d giây",
            "midi.full.help": "Ứng dụng sẽ nghe thử/xuất toàn bộ bài với phần mở đầu mượt.",
            "full.song.help": "Nghe thử và xuất toàn bộ bài, không cắt đoạn.",
            "trim.help": "Kéo hai đầu mốc để chọn độ dài tuỳ ý.",
            "trim.use.full": "Dùng toàn bộ bài",
            "trim.use.full.help": "Tắt mục này nếu muốn tự chọn một đoạn bất kỳ.",
            "intro.label": "Mở đầu",
            "intro.toggle.title": "Thêm phần mở đầu",
            "intro.timing.title": "Canh phần mở đầu",
            "intro.auto.help": "Ứng dụng tự cắt phần mở đầu để khớp với nốt đầu tiên.",
            "intro.manual.help": "Kéo độ dài phần mở đầu rồi nghe thử tới khi đoạn nối tự nhiên.",
            "intro.disabled.help": "Đã tắt phần mở đầu. Nghe thử và xuất sẽ chỉ dùng đoạn nhạc đã chọn.",
            "intro.manual.toggle": "Tự chỉnh độ dài mở đầu",
            "intro.manual.toggle.help": "Bật nếu muốn tự kéo phần mở đầu dài/ngắn theo ý.",
            "intro.length": "Độ dài mở đầu",
            "intro.preview": "Nghe mở đầu + đoạn chọn",
            "song.label": "Bài hát",
            "selected.segment": "Đoạn đã chọn",
            "trim.drag.help": "Kéo hai đầu mốc để chọn đoạn sẽ phát sau phần mở đầu.",
            "waveform.energy": "Cường độ",
            "trim.full.description": "Từ %@",
            "trim.full.only.description": "Toàn bộ bài",
            "trim.range.description": "%@ từ %@",
            "start": "Bắt đầu",
            "midi.duration": "Bài hát dài khoảng %d giây. Ứng dụng sẽ dùng toàn bộ bài.",
            "full.duration": "Bài hát dài khoảng %@. Chế độ toàn bộ bài đang bật.",
            "file.duration": "Tệp dài khoảng %@. Đoạn hiện tại: %@.",
            "choose.style": "Chọn phong cách",
            "remix": "Phối lại",
            "remix.midi.help": "Phối lại giữ giai điệu chính ở nhạc cụ lead, chỉ thêm bass, nền hợp âm hoặc điểm nhấn cuối câu thật thoáng.",
            "remix.unavailable": "Phối lại hỗ trợ bài hát và ảnh bản nhạc. Tệp âm thanh sẽ giữ bản dựng hiện tại.",
            "export.title": "Xuất / Chia sẻ / Lưu",
            "format": "Định dạng",
            "create.video": "Tạo video MP4",
            "video.export.loading": "Đang tạo video...",
            "export.audio.loading": "Đang xuất âm thanh...",
            "share.exported": "Chia sẻ tệp đã xuất",
            "save.draft": "Lưu bản nháp",
            "output": "Đầu ra: %@",
            "exported": "Đã xuất: %@",
            "video.settings": "Cài đặt video",
            "visual.media": "Nền & avatar",
            "visual.media.help": "Chọn media cho preview video. Nút sẽ đổi sang ảnh nền và avatar đã chọn.",
            "avatar.rotate": "Xoay avatar",
            "avatar.rotate.help": "Cho ảnh đại diện ở giữa xoay nhẹ khi nhạc phát.",
            "video.overlay.tint": "Màu phủ video",
            "overlay.none": "Không phủ",
            "overlay.softDark": "Tối mềm",
            "overlay.neonPink": "Neon hồng",
            "overlay.cyanBlue": "Xanh cyan",
            "overlay.sunset": "Hoàng hôn",
            "overlay.deepViolet": "Tím sâu",
            "visualizer.styles": "Kiểu sóng nhạc",
            "aspect.ratio": "Tỷ lệ khung hình",
            "quality": "Chất lượng",
            "compression.quality": "Chất lượng nén",
            "video.help": "Video sẽ dùng âm thanh đang dựng, nền ảnh/video, ảnh đại diện và kiểu sóng nhạc đã chọn.",
            "wave.review": "Xem Sóng Nhạc",
            "close": "Đóng",
            "default.wave": "Mẫu sóng mặc định",
            "visualizer.circularBars": "Vòng tròn",
            "visualizer.horizontalBars": "Thanh ngang",
            "visualizer.linearStroke": "Đường mềm",
            "visualizer.concentricRings": "Vòng đồng tâm",
            "visualizer.blob": "Khối nhịp",
            "visualizer.mirrorBars": "Thanh đối xứng",
            "visualizer.neonTunnel": "Đường hầm neon",
            "visualizer.particleOrbit": "Hạt quỹ đạo",
            "visualizer.spectrumGrid": "Lưới phổ nhạc",
            "visualizer.ribbonWave": "Dải sóng mềm",
            "visualizer.colors": "Bộ màu sóng",
            "palette.iconNeon": "Neon biểu tượng",
            "palette.aurora": "Cực quang",
            "palette.candy": "Kẹo ngọt",
            "palette.ocean": "Đại dương",
            "palette.sunset": "Hoàng hôn",
            "palette.monoGlow": "Trắng phát sáng",
            "pause.review": "Tạm dừng xem thử",
            "play.review.short": "Xem thử",
            "preview": "Xem thử",
            "render.pending": "Đang chờ dựng",
            "play.full.file": "Phát toàn bộ tệp",
            "preview.playing": "Đang phát thử đoạn đã chọn.",
            "preview.ready": "Đã sẵn sàng để nghe thử.",
            "preview.unavailable": "Chọn bài hát, âm thanh hoặc ảnh bản nhạc để nghe thử.",
            "export.action": "Xuất %@",
            "input.midi.subtitle": "Chuyển nốt sang giai điệu rõ tiếng.",
            "input.audio.subtitle": "Biến đoạn âm thanh thành phiên bản nhạc chuông mềm mại.",
            "input.sheet.subtitle": "Dựng nhạc chuông từ bản nhạc và motif chính.",
            "input.midi.name": "Bài hát",
            "input.audio.name": "Âm thanh",
            "input.sheet.name": "Bản nhạc",
            "style.organic.name": "Tự nhiên",
            "style.classic.name": "Cổ điển",
            "style.cute.name": "Dễ thương",
            "style.chill.name": "Thư giãn",
            "style.fast.name": "Nhanh",
            "style.organic.desc": "Giữ bài hát tự nhiên nhất có thể, gần như không chỉnh.",
            "style.classic.desc": "Âm gõ sạch, cân bằng và dễ dùng mỗi ngày.",
            "style.cute.desc": "Sáng hơn, vui hơn, hợp nhạc chuông cá tính.",
            "style.chill.desc": "Êm, thưa nhịp, nghe thư giãn và không gắt.",
            "style.fast.desc": "Tempo cao, tấn công nhanh, bắt tai hơn.",
            "style.accent.natural": "Nguyên bản",
            "style.accent.amber": "Hổ phách",
            "style.accent.peach": "Đào",
            "style.accent.teal": "Xanh ngọc",
            "style.accent.coral": "San hô",
            "remix.none.desc": "Giữ giai điệu gốc rõ nhất.",
            "remix.none.name": "Không phối lại",
            "remix.softBand.name": "Dàn nhạc nhẹ",
            "remix.sparkle.name": "Lấp lánh",
            "remix.cinematic.name": "Điện ảnh",
            "preview.title.clean": "Tiếng chuông %@",
            "preview.title.remix": "Tiếng chuông %@ + %@",
            "remix.softBand.desc": "Thêm bass nhẹ ở đầu ô nhịp và nền hợp âm ấm.",
            "remix.sparkle.desc": "Thêm tiếng chuông đáp ở cuối câu, không chen vào mọi nốt.",
            "remix.cinematic.desc": "Thêm bass tròn, nền ấm và dây mềm dưới giai điệu.",
            "export.mp3.helper": "Bản chia sẻ phổ biến, dễ dùng ngoài iPhone.",
            "export.m4r.helper": "Sẵn sàng dùng làm nhạc chuông iPhone.",
            "export.needImport": "Cần chọn bài hát hoặc âm thanh trước khi xuất.",
            "export.audio.m4r": "Đoạn âm thanh đã chọn sẽ được xuất thành M4R để dùng làm nhạc chuông.",
            "export.midi.m4r": "Bài hát sẽ được dựng thành âm thanh rồi xuất thành M4R.",
            "export.sheet.m4r": "Bản nhạc sẽ được đọc hợp âm, dựng âm thanh rồi xuất thành M4R.",
            "export.audio.mp3": "Đoạn âm thanh đã chọn sẽ được xuất thành MP3 để dễ chia sẻ.",
            "export.midi.mp3": "Bài hát sẽ được dựng thành âm thanh rồi xuất thành MP3.",
            "export.sheet.mp3": "Bản nhạc sẽ được đọc hợp âm, dựng âm thanh rồi xuất thành MP3.",
            "status.noImport": "Chưa nhập tệp.",
            "status.importing": "Đang nạp và chuẩn bị...",
            "status.audioImported": "Đã nhập âm thanh và sẵn sàng nghe thử/xuất.",
            "status.midiImported": "Đã chọn bài hát và sẵn sàng nghe thử/xuất.",
            "status.sheetMelody": "Đã đọc bản nhạc và dựng giai điệu từ %d nốt.",
            "status.sheetChords": "Chưa bắt được đầu nốt rõ, dùng vòng hợp âm từ %d hợp âm.",
            "status.previewAudio": "Đang nghe thử đoạn âm thanh %@.",
            "status.previewMidi": "Đang nghe thử bài hát %@.",
            "status.previewSheet": "Đang nghe thử bản nhạc %@.",
            "status.previewCut": "Đang nghe đoạn đã chọn %@.",
            "status.previewPreparing": "Đang chuẩn bị bản nghe thử...",
            "status.previewFailed": "Không thể khởi chạy phần nghe thử.",
            "status.exportingM4R": "Đang xuất nhạc chuông M4R...",
            "status.encodingMP3": "Đang mã hóa MP3...",
            "status.exportDone": "Xuất xong. Có thể chia sẻ tệp nhạc chuông ngay.",
            "status.renderVideoAudio": "Đang dựng âm thanh cho video...",
            "status.renderVideo": "Đang dựng video sóng nhạc...",
            "status.videoDone": "Tạo video xong. Có thể chia sẻ MP4 ngay.",
            "status.savingVideoToPhotos": "Đang lưu video vào Ảnh...",
            "status.videoSavedToPhotos": "Đã lưu video vào Ảnh. Vẫn có thể chia sẻ MP4.",
            "status.fullPreview": "Đang phát toàn bộ tệp âm thanh.",
            "status.fullPreviewFailed": "Không thể nghe thử toàn bộ tệp.",
            "status.previewStopped": "Đã dừng nghe thử.",
            "status.previewFinished": "Đã phát thử xong.",
            "error.previewSourceRequired": "Hãy chọn bài hát, âm thanh hoặc ảnh bản nhạc trước khi nghe thử.",
            "error.previewAudio": "Không thể phát thử âm thanh: %@",
            "error.previewMIDI": "Không thể phát thử bài hát: %@",
            "error.previewSheet": "Không thể phát thử bản nhạc: %@",
            "error.fullFileAudioOnly": "Phát toàn bộ tệp hiện chỉ hỗ trợ Âm thanh.",
            "error.fullFileAudioFailed": "Không thể phát toàn bộ tệp âm thanh: %@",
            "error.exportSourceRequired": "Xuất tệp cần bài hát hoặc âm thanh đã chọn.",
            "error.exportFailed": "Xuất thất bại: %@",
            "error.videoSourceRequired": "Tạo video cần bài hát, âm thanh hoặc ảnh bản nhạc đã chọn.",
            "error.videoFailed": "Tạo video thất bại: %@",
            "error.saveVideoToPhotos": "Video đã tạo xong nhưng chưa lưu được vào Ảnh: %@",
            "error.photoData": "Không đọc được dữ liệu ảnh từ Ảnh.",
            "error.videoHasNoAudio": "Video đã chọn không có track âm thanh.",
            "error.videoAudioExportFailed": "Không tách được âm thanh từ video đã chọn.",
            "engine.cannotCreateExporter": "Không tạo được phiên xuất âm thanh.",
            "engine.cannotCreatePCMBuffer": "Không tạo được bộ đệm âm thanh để dựng/xuất.",
            "engine.invalidImportedDuration": "Không đọc được độ dài hợp lệ từ tệp đã chọn.",
            "engine.invalidAISheet": "Bản nhạc AI JSON không hợp lệ. %@",
            "engine.incompatibleAudioFormats": "Không thể dựng bản nghe thử vì định dạng âm thanh không tương thích.",
            "engine.manualRenderingFailed": "Dựng bài hát sang âm thanh thất bại.",
            "engine.midiAnalysisFailed": "Không phân tích được giai điệu để tạo chuyển tiếp, mã lỗi %@.",
            "engine.missingSoundBank": "Không tìm thấy bộ âm thanh trên hệ thống.",
            "engine.mp3EncodingFailed": "Bộ mã hóa MP3 lỗi với mã %@.",
            "engine.previewPlaybackFailed": "Bộ phát thử không bắt đầu phát tiếng.",
            "engine.unsupportedSheetImage": "Bản nhạc hiện hỗ trợ ảnh JPG/PNG rõ nét. PDF sẽ được thêm sau.",
            "engine.unsupportedMP3Format": "Không tạo được định dạng MP3 phù hợp.",
            "engine.videoEncodingFailed": "Không tạo được video sóng nhạc.",
            "engine.photoLibraryDenied": "Chưa được cấp quyền lưu vào Ảnh."
        ],
        .english: englishBase
    ].merging(translatedCommonLanguages, uniquingKeysWith: { current, _ in current })

    private static let translatedCommonLanguages: [AppLanguage: [String: String]] = [
        .chineseSimplified: common(
            appTitle: "铃声工作室", settings: "设置", language: "语言", done: "完成", noSong: "未选择歌曲",
            choose: "选择歌曲后点击播放预览波形。", importFile: "导入文件", browse: "浏览文件", sheet: "从照片选择乐谱",
            input: "选择输入类型", style: "选择风格", remix: "混音", export: "导出 / 分享 / 保存",
            video: "视频设置", wave: "波形预览", createVideo: "创建 MP4 视频", save: "保存草稿"
        ),
        .spanish: common(
            appTitle: "Estudio de Tonos", settings: "Ajustes", language: "Idioma", done: "Listo", noSong: "No hay canción seleccionada",
            choose: "Elige una canción y pulsa reproducir para ver la onda.", importFile: "Importar archivo", browse: "Explorar archivos", sheet: "Elegir partitura desde Fotos",
            input: "Elegir tipo de entrada", style: "Elegir estilo", remix: "Remix", export: "Exportar / Compartir / Guardar",
            video: "Ajustes de video", wave: "Vista de onda", createVideo: "Crear video MP4", save: "Guardar borrador"
        ),
        .hindi: common(
            appTitle: "रिंगटोन स्टूडियो", settings: "सेटिंग्स", language: "भाषा", done: "पूर्ण", noSong: "कोई गीत चयनित नहीं",
            choose: "गीत चुनें, फिर वेव प्रीव्यू के लिए प्ले दबाएँ।", importFile: "फ़ाइल आयात करें", browse: "फ़ाइलें ब्राउज़ करें", sheet: "Photos से शीट चुनें",
            input: "इनपुट प्रकार चुनें", style: "स्टाइल चुनें", remix: "रीमिक्स", export: "निर्यात / शेयर / सेव",
            video: "वीडियो सेटिंग्स", wave: "वेव समीक्षा", createVideo: "MP4 वीडियो बनाएँ", save: "ड्राफ्ट सेव करें"
        ),
        .arabic: common(
            appTitle: "استوديو النغمات", settings: "الإعدادات", language: "اللغة", done: "تم", noSong: "لم يتم اختيار أغنية",
            choose: "اختر أغنية ثم اضغط تشغيل لمعاينة الموجة.", importFile: "استيراد ملف", browse: "تصفح الملفات", sheet: "اختر النوتة من الصور",
            input: "اختر نوع الإدخال", style: "اختر النمط", remix: "ريمكس", export: "تصدير / مشاركة / حفظ",
            video: "إعدادات الفيديو", wave: "معاينة الموجة", createVideo: "إنشاء فيديو MP4", save: "حفظ المسودة"
        ),
        .french: common(
            appTitle: "Studio de Sonneries", settings: "Réglages", language: "Langue", done: "OK", noSong: "Aucune chanson sélectionnée",
            choose: "Choisissez un morceau puis lancez la lecture pour prévisualiser l’onde.", importFile: "Importer un fichier", browse: "Parcourir les fichiers", sheet: "Choisir une partition depuis Photos",
            input: "Choisir le type d’entrée", style: "Choisir le style", remix: "Remix", export: "Exporter / Partager / Enregistrer",
            video: "Réglages vidéo", wave: "Aperçu de l’onde", createVideo: "Créer une vidéo MP4", save: "Enregistrer le brouillon"
        ),
        .german: common(
            appTitle: "Klingelton Studio", settings: "Einstellungen", language: "Sprache", done: "Fertig", noSong: "Kein Song ausgewählt",
            choose: "Wähle einen Song und tippe auf Play, um die Welle zu sehen.", importFile: "Datei importieren", browse: "Dateien durchsuchen", sheet: "Noten aus Fotos wählen",
            input: "Eingabetyp wählen", style: "Stil wählen", remix: "Remix", export: "Exportieren / Teilen / Speichern",
            video: "Videoeinstellungen", wave: "Wellen-Vorschau", createVideo: "MP4-Video erstellen", save: "Entwurf speichern"
        ),
        .japanese: common(
            appTitle: "着信音スタジオ", settings: "設定", language: "言語", done: "完了", noSong: "曲が選択されていません",
            choose: "曲を選んで再生すると波形をプレビューできます。", importFile: "ファイルを読み込む", browse: "ファイルを参照", sheet: "写真から楽譜を選択",
            input: "入力タイプを選択", style: "スタイルを選択", remix: "リミックス", export: "書き出し / 共有 / 保存",
            video: "ビデオ設定", wave: "波形レビュー", createVideo: "MP4動画を作成", save: "下書きを保存"
        ),
        .korean: common(
            appTitle: "벨소리 스튜디오", settings: "설정", language: "언어", done: "완료", noSong: "선택된 노래 없음",
            choose: "노래를 선택한 뒤 재생하여 웨이브를 미리 보세요.", importFile: "파일 가져오기", browse: "파일 찾아보기", sheet: "사진에서 악보 선택",
            input: "입력 유형 선택", style: "스타일 선택", remix: "리믹스", export: "내보내기 / 공유 / 저장",
            video: "비디오 설정", wave: "웨이브 미리보기", createVideo: "MP4 비디오 만들기", save: "초안 저장"
        ),
        .portuguese: common(
            appTitle: "Estúdio de Toques", settings: "Configurações", language: "Idioma", done: "Concluir", noSong: "Nenhuma música selecionada",
            choose: "Escolha uma música e toque em play para pré-visualizar a onda.", importFile: "Importar arquivo", browse: "Procurar arquivos", sheet: "Escolher partitura nas Fotos",
            input: "Escolher tipo de entrada", style: "Escolher estilo", remix: "Remix", export: "Exportar / Compartilhar / Salvar",
            video: "Configurações de vídeo", wave: "Prévia da onda", createVideo: "Criar vídeo MP4", save: "Salvar rascunho"
        ),
        .russian: common(
            appTitle: "Студия Рингтонов", settings: "Настройки", language: "Язык", done: "Готово", noSong: "Песня не выбрана",
            choose: "Выберите песню и нажмите Play для предпросмотра волны.", importFile: "Импорт файла", browse: "Выбрать файлы", sheet: "Выбрать ноты из Фото",
            input: "Выберите тип ввода", style: "Выберите стиль", remix: "Ремикс", export: "Экспорт / Поделиться / Сохранить",
            video: "Настройки видео", wave: "Просмотр волны", createVideo: "Создать MP4 видео", save: "Сохранить черновик"
        ),
        .indonesian: common(
            appTitle: "Studio Nada Dering", settings: "Pengaturan", language: "Bahasa", done: "Selesai", noSong: "Belum ada lagu dipilih",
            choose: "Pilih lagu lalu tekan play untuk melihat gelombang.", importFile: "Impor File", browse: "Telusuri File", sheet: "Pilih Sheet dari Foto",
            input: "Pilih Tipe Input", style: "Pilih Gaya", remix: "Remix", export: "Ekspor / Bagikan / Simpan",
            video: "Pengaturan Video", wave: "Review Gelombang", createVideo: "Buat Video MP4", save: "Simpan Draft"
        ),
        .thai: common(
            appTitle: "สตูดิโอริงโทน", settings: "การตั้งค่า", language: "ภาษา", done: "เสร็จ", noSong: "ยังไม่ได้เลือกเพลง",
            choose: "เลือกเพลงแล้วกดเล่นเพื่อดูตัวอย่างคลื่นเสียง", importFile: "นำเข้าไฟล์", browse: "เรียกดูไฟล์", sheet: "เลือกโน้ตจากรูปภาพ",
            input: "เลือกประเภทอินพุต", style: "เลือกสไตล์", remix: "รีมิกซ์", export: "ส่งออก / แชร์ / บันทึก",
            video: "ตั้งค่าวิดีโอ", wave: "ตัวอย่างคลื่น", createVideo: "สร้างวิดีโอ MP4", save: "บันทึกฉบับร่าง"
        ),
        .italian: common(
            appTitle: "Studio Suonerie", settings: "Impostazioni", language: "Lingua", done: "Fine", noSong: "Nessun brano selezionato",
            choose: "Scegli un brano e premi play per vedere l’onda.", importFile: "Importa file", browse: "Sfoglia file", sheet: "Scegli spartito da Foto",
            input: "Scegli tipo di input", style: "Scegli stile", remix: "Remix", export: "Esporta / Condividi / Salva",
            video: "Impostazioni video", wave: "Anteprima onda", createVideo: "Crea video MP4", save: "Salva bozza"
        ),
        .turkish: common(
            appTitle: "Zil Sesi Stüdyosu", settings: "Ayarlar", language: "Dil", done: "Bitti", noSong: "Şarkı seçilmedi",
            choose: "Bir şarkı seçin ve dalga önizlemesi için oynata basın.", importFile: "Dosya İçe Aktar", browse: "Dosyalara Göz At", sheet: "Fotoğraflardan Nota Seç",
            input: "Giriş Türünü Seç", style: "Stil Seç", remix: "Remix", export: "Dışa Aktar / Paylaş / Kaydet",
            video: "Video Ayarları", wave: "Dalga Önizleme", createVideo: "MP4 Video Oluştur", save: "Taslağı Kaydet"
        )
    ]

    private static func common(
        appTitle: String,
        settings: String,
        language: String,
        done: String,
        noSong: String,
        choose: String,
        importFile: String,
        browse: String,
        sheet: String,
        input: String,
        style: String,
        remix: String,
        export: String,
        video: String,
        wave: String,
        createVideo: String,
        save: String
    ) -> [String: String] {
        var values: [String: String] = [:]
        values["saved.banner"] = save
        values["app.title"] = appTitle
        values["settings.title"] = settings
        values["settings.language"] = language
        values["settings.app.info"] = settings
        values["settings.version"] = "v%@"
        values["done"] = done
        values["no.song"] = noSong
        values["no.song.long"] = noSong
        values["choose.song.prompt"] = choose
        values["current.project"] = appTitle
        values["action.trim"] = "Cut"
        values["action.customize"] = style
        values["action.customize.subtitle"] = video
        values["action.export"] = export
        values["trim.editor.title"] = "Cut"
        values["customize.editor.title"] = style
        values["export.editor.title"] = export
        values["history.title"] = "History"
        values["history.recent"] = "History"
        values["history.viewAll"] = done
        values["history.count"] = "%d"
        values["history.empty"] = noSong
        values["history.clear"] = done
        values["history.kind.import"] = importFile
        values["history.kind.audio"] = export
        values["history.kind.video"] = createVideo
        values["import.prompt"] = "\(importFile): MIDI / Audio / Sheet"
        values["play.review"] = "▶ \(wave)"
        values["stop.preview"] = "Ⅱ \(wave)"
        values["preview.loading"] = "..."
        values["preview.cut"] = "▶"
        values["background"] = "▣"
        values["avatar"] = "◎"
        values["import.file"] = importFile
        values["browse.files"] = browse
        values["choose.video.audio.photos"] = "Video → Audio"
        values["choose.sheet.photos"] = sheet
        values["import.help"] = "\(importFile): MIDI, Audio, Video → Audio, Sheet, JSON, SMV."
        values["choose.input.type"] = input
        values["trim.full.midi"] = "MIDI"
        values["trim.full.song"] = done
        values["trim.segment"] = "Custom"
        values["trim.full.badge"] = done
        values["seconds"] = "%d s"
        values["midi.full.help"] = "MIDI: \(export)."
        values["full.song.help"] = "\(export)."
        values["trim.help"] = "Custom."
        values["trim.use.full"] = done
        values["trim.use.full.help"] = "Custom."
        values["intro.label"] = "Intro"
        values["intro.toggle.title"] = "Intro"
        values["intro.timing.title"] = "Intro"
        values["intro.auto.help"] = "Auto intro."
        values["intro.manual.help"] = "Adjust intro."
        values["intro.disabled.help"] = "Intro off."
        values["intro.manual.toggle"] = "Intro"
        values["intro.manual.toggle.help"] = "Adjust intro."
        values["intro.length"] = "Intro"
        values["intro.preview"] = "▶ Intro"
        values["song.label"] = input
        values["selected.segment"] = done
        values["trim.drag.help"] = "Drag."
        values["waveform.energy"] = wave
        values["trim.full.description"] = "MIDI %@"
        values["trim.full.only.description"] = done
        values["trim.range.description"] = "%@ / %@"
        values["start"] = "0:00"
        values["midi.duration"] = "MIDI: %d s."
        values["full.duration"] = "%@."
        values["file.duration"] = "%@: %@."
        values["choose.style"] = style
        values["remix"] = remix
        values["remix.midi.help"] = "\(remix): MIDI / \(sheet)."
        values["remix.unavailable"] = "Audio."
        values["export.title"] = export
        values["format"] = "MP3 / M4R"
        values["video.settings"] = video
        values["visual.media"] = video
        values["visual.media.help"] = "\(video)."
        values["avatar.rotate"] = "Avatar"
        values["avatar.rotate.help"] = video
        values["video.overlay.tint"] = video
        values["overlay.none"] = "None"
        values["overlay.softDark"] = "Dark"
        values["overlay.neonPink"] = "Pink"
        values["overlay.cyanBlue"] = "Cyan"
        values["overlay.sunset"] = "Sunset"
        values["overlay.deepViolet"] = "Violet"
        values["visualizer.styles"] = wave
        values["aspect.ratio"] = "16:9 / 9:16 / 1:1"
        values["quality"] = "HD"
        values["compression.quality"] = "%"
        values["video.help"] = "\(video): Audio + \(wave)."
        values["wave.review"] = wave
        values["close"] = done
        values["default.wave"] = wave
        values["visualizer.circularBars"] = wave
        values["visualizer.horizontalBars"] = wave
        values["visualizer.linearStroke"] = wave
        values["visualizer.concentricRings"] = wave
        values["visualizer.blob"] = wave
        values["visualizer.mirrorBars"] = wave
        values["visualizer.neonTunnel"] = wave
        values["visualizer.particleOrbit"] = wave
        values["visualizer.spectrumGrid"] = wave
        values["visualizer.ribbonWave"] = wave
        values["visualizer.colors"] = wave
        values["palette.iconNeon"] = "Neon"
        values["palette.aurora"] = "Aurora"
        values["palette.candy"] = "Candy"
        values["palette.ocean"] = "Ocean"
        values["palette.sunset"] = "Sunset"
        values["palette.monoGlow"] = "Mono"
        values["pause.review"] = "Ⅱ \(wave)"
        values["play.review.short"] = "▶ \(wave)"
        values["preview"] = wave
        values["render.pending"] = "..."
        values["play.full.file"] = "▶ Audio"
        values["preview.playing"] = "▶ \(wave)"
        values["preview.ready"] = wave
        values["preview.unavailable"] = noSong
        values["export.action"] = "\(export) %@"
        values["input.midi.subtitle"] = "MIDI"
        values["input.audio.subtitle"] = "Audio"
        values["input.sheet.subtitle"] = sheet
        values["input.midi.name"] = "MIDI"
        values["input.audio.name"] = "Audio"
        values["input.sheet.name"] = sheet
        values["style.organic.name"] = "0"
        values["style.classic.name"] = "1"
        values["style.cute.name"] = "2"
        values["style.chill.name"] = "3"
        values["style.fast.name"] = "4"
        values["style.organic.desc"] = style
        values["style.classic.desc"] = style
        values["style.cute.desc"] = style
        values["style.chill.desc"] = style
        values["style.fast.desc"] = style
        values["style.accent.natural"] = "0"
        values["style.accent.amber"] = "1"
        values["style.accent.peach"] = "2"
        values["style.accent.teal"] = "3"
        values["style.accent.coral"] = "4"
        values["remix.none.desc"] = remix
        values["remix.none.name"] = "0"
        values["remix.softBand.name"] = "1"
        values["remix.sparkle.name"] = "2"
        values["remix.cinematic.name"] = "3"
        values["preview.title.clean"] = "%@"
        values["preview.title.remix"] = "%@ + %@"
        values["remix.softBand.desc"] = remix
        values["remix.sparkle.desc"] = remix
        values["remix.cinematic.desc"] = remix
        values["export.mp3.helper"] = "MP3"
        values["export.m4r.helper"] = "M4R"
        values["export.needImport"] = importFile
        values["export.audio.m4r"] = "Audio → M4R"
        values["export.midi.m4r"] = "MIDI → M4R"
        values["export.sheet.m4r"] = "\(sheet) → M4R"
        values["export.audio.mp3"] = "Audio → MP3"
        values["export.midi.mp3"] = "MIDI → MP3"
        values["export.sheet.mp3"] = "\(sheet) → MP3"
        values["status.noImport"] = noSong
        values["status.importing"] = "..."
        values["status.audioImported"] = "Audio"
        values["status.midiImported"] = "MIDI"
        values["status.sheetMelody"] = "\(sheet): %d"
        values["status.sheetChords"] = "\(sheet): %d"
        values["status.previewAudio"] = "Audio %@"
        values["status.previewMidi"] = "MIDI %@"
        values["status.previewSheet"] = "\(sheet) %@"
        values["status.previewCut"] = "%@"
        values["status.previewPreparing"] = "..."
        values["status.previewFailed"] = noSong
        values["status.exportingM4R"] = "\(export) M4R..."
        values["status.encodingMP3"] = "MP3..."
        values["status.exportDone"] = export
        values["status.renderVideoAudio"] = "Audio..."
        values["status.renderVideo"] = "\(video)..."
        values["status.videoDone"] = video
        values["status.savingVideoToPhotos"] = "\(save)..."
        values["status.videoSavedToPhotos"] = save
        values["status.fullPreview"] = "Audio"
        values["status.fullPreviewFailed"] = noSong
        values["status.previewStopped"] = done
        values["status.previewFinished"] = done
        values["error.previewSourceRequired"] = importFile
        values["error.previewAudio"] = "Audio: %@"
        values["error.previewMIDI"] = "MIDI: %@"
        values["error.previewSheet"] = "\(sheet): %@"
        values["error.fullFileAudioOnly"] = "Audio"
        values["error.fullFileAudioFailed"] = "Audio: %@"
        values["error.exportSourceRequired"] = importFile
        values["error.exportFailed"] = "\(export): %@"
        values["error.videoSourceRequired"] = importFile
        values["error.videoFailed"] = "\(video): %@"
        values["error.saveVideoToPhotos"] = "\(video): %@"
        values["error.photoData"] = sheet
        values["error.videoHasNoAudio"] = "Video: Audio"
        values["error.videoAudioExportFailed"] = "Video → Audio"
        values["engine.cannotCreateExporter"] = export
        values["engine.cannotCreatePCMBuffer"] = "Audio"
        values["engine.invalidImportedDuration"] = importFile
        values["engine.invalidAISheet"] = "\(sheet): %@"
        values["engine.incompatibleAudioFormats"] = "Audio"
        values["engine.manualRenderingFailed"] = "MIDI"
        values["engine.midiAnalysisFailed"] = "MIDI %@"
        values["engine.missingSoundBank"] = "Audio"
        values["engine.mp3EncodingFailed"] = "MP3 %@"
        values["engine.previewPlaybackFailed"] = wave
        values["engine.unsupportedSheetImage"] = sheet
        values["engine.unsupportedMP3Format"] = "MP3"
        values["engine.videoEncodingFailed"] = video
        values["engine.photoLibraryDenied"] = "Photos"
        values["create.video"] = createVideo
        values["video.export.loading"] = "\(createVideo)..."
        values["export.audio.loading"] = "\(export)..."
        values["save.draft"] = save
        values["share.exported"] = export
        values["output"] = "→ %@"
        values["exported"] = "✓ %@"
        return values
    }
}

extension InputType {
    func displayName(language: AppLanguage) -> String {
        switch self {
        case .midi: return language.text("input.midi.name")
        case .audio: return language.text("input.audio.name")
        case .sheet: return language.text("input.sheet.name")
        }
    }

    func subtitle(language: AppLanguage) -> String {
        switch self {
        case .midi: return language.text("input.midi.subtitle")
        case .audio: return language.text("input.audio.subtitle")
        case .sheet: return language.text("input.sheet.subtitle")
        }
    }
}

extension MarimbaStyle {
    func displayName(language: AppLanguage) -> String {
        switch self {
        case .organic: return language.text("style.organic.name")
        case .classic: return language.text("style.classic.name")
        case .cute: return language.text("style.cute.name")
        case .chill: return language.text("style.chill.name")
        case .fast: return language.text("style.fast.name")
        }
    }

    func description(language: AppLanguage) -> String {
        switch self {
        case .organic: return language.text("style.organic.desc")
        case .classic: return language.text("style.classic.desc")
        case .cute: return language.text("style.cute.desc")
        case .chill: return language.text("style.chill.desc")
        case .fast: return language.text("style.fast.desc")
        }
    }

    func accent(language: AppLanguage) -> String {
        switch self {
        case .organic: return language.text("style.accent.natural")
        case .classic: return language.text("style.accent.amber")
        case .cute: return language.text("style.accent.peach")
        case .chill: return language.text("style.accent.teal")
        case .fast: return language.text("style.accent.coral")
        }
    }
}

extension MIDIRemixMode {
    func displayName(language: AppLanguage) -> String {
        switch self {
        case .none: return language.text("remix.none.name")
        case .softBand: return language.text("remix.softBand.name")
        case .sparkle: return language.text("remix.sparkle.name")
        case .cinematic: return language.text("remix.cinematic.name")
        }
    }

    func description(language: AppLanguage) -> String {
        switch self {
        case .none: return language.text("remix.none.desc")
        case .softBand: return language.text("remix.softBand.desc")
        case .sparkle: return language.text("remix.sparkle.desc")
        case .cinematic: return language.text("remix.cinematic.desc")
        }
    }
}

extension ExportFormat {
    func helperText(language: AppLanguage) -> String {
        switch self {
        case .mp3: return language.text("export.mp3.helper")
        case .m4r: return language.text("export.m4r.helper")
        }
    }
}

extension VisualizerStyle {
    func displayName(language: AppLanguage) -> String {
        switch self {
        case .circularBars: return language.text("visualizer.circularBars")
        case .horizontalBars: return language.text("visualizer.horizontalBars")
        case .linearStroke: return language.text("visualizer.linearStroke")
        case .concentricRings: return language.text("visualizer.concentricRings")
        case .blob: return language.text("visualizer.blob")
        case .mirrorBars: return language.text("visualizer.mirrorBars")
        case .neonTunnel: return language.text("visualizer.neonTunnel")
        case .particleOrbit: return language.text("visualizer.particleOrbit")
        case .spectrumGrid: return language.text("visualizer.spectrumGrid")
        case .ribbonWave: return language.text("visualizer.ribbonWave")
        }
    }
}

extension VisualizerColorPalette {
    func displayName(language: AppLanguage) -> String {
        switch self {
        case .iconNeon: return language.text("palette.iconNeon")
        case .aurora: return language.text("palette.aurora")
        case .candy: return language.text("palette.candy")
        case .ocean: return language.text("palette.ocean")
        case .sunset: return language.text("palette.sunset")
        case .monoGlow: return language.text("palette.monoGlow")
        }
    }
}

extension VideoOverlayTint {
    func displayName(language: AppLanguage) -> String {
        switch self {
        case .none: return language.text("overlay.none")
        case .softDark: return language.text("overlay.softDark")
        case .neonPink: return language.text("overlay.neonPink")
        case .cyanBlue: return language.text("overlay.cyanBlue")
        case .sunset: return language.text("overlay.sunset")
        case .deepViolet: return language.text("overlay.deepViolet")
        }
    }
}

extension RingtoneDraft {
    func trimDescription(language: AppLanguage) -> String {
        if useFullDuration {
            return language.text("trim.full.only.description")
        }

        if inputType == .midi {
            return language.text("trim.full.description", RingtoneDraft.clockLabel(trimStart))
        }

        return language.text(
            "trim.range.description",
            RingtoneDraft.clockLabel(trimDuration),
            RingtoneDraft.clockLabel(trimStart)
        )
    }

    func previewTitle(language: AppLanguage) -> String {
        let styleName = style.displayName(language: language)
        if remixMode == .none {
            return language.text("preview.title.clean", styleName)
        }

        return language.text("preview.title.remix", styleName, remixMode.displayName(language: language))
    }

    func exportSupportMessage(language: AppLanguage) -> String {
        if !supportsExport {
            return language.text("export.needImport")
        }

        switch exportFormat {
        case .m4r:
            switch inputType {
            case .audio: return language.text("export.audio.m4r")
            case .midi: return language.text("export.midi.m4r")
            case .sheet: return language.text("export.sheet.m4r")
            }
        case .mp3:
            switch inputType {
            case .audio: return language.text("export.audio.mp3")
            case .midi: return language.text("export.midi.mp3")
            case .sheet: return language.text("export.sheet.mp3")
            }
        }
    }
}
