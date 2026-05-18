//
//  ContentView.swift
//  RingtoneMaker
//
//  Created by Nguyễn Thành Đạt on 25/4/26.
//

import SwiftUI
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers
import AVFoundation

struct ContentView: View {
    @State private var draft: RingtoneDraft
    @State private var showingSavedBanner = false
    @AppStorage("appLanguageCode") private var appLanguageCode = AppLanguage.vietnamese.rawValue

    init() {
        let launchArguments = ProcessInfo.processInfo.arguments
        if let languageIndex = launchArguments.firstIndex(of: "-appLanguageCode"),
           launchArguments.indices.contains(languageIndex + 1) {
            UserDefaults.standard.set(launchArguments[languageIndex + 1], forKey: "appLanguageCode")
        }

        let initialDraft = launchArguments.contains("-snapshotDemo")
            ? RingtoneDraft.snapshotDemo()
            : RingtoneDraft()
        _draft = State(initialValue: initialDraft)
    }

    private var language: AppLanguage {
        AppLanguage.resolve(appLanguageCode)
    }

    var body: some View {
        MarimbaStudioView(draft: $draft) {
            showingSavedBanner = true
        }
        .overlay(alignment: .top) {
            if showingSavedBanner {
                bannerView
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: showingSavedBanner)
        .preferredColorScheme(.dark)
        .onChange(of: showingSavedBanner) { _, isVisible in
            guard isVisible else { return }

            Task {
                try? await Task.sleep(for: .seconds(2))
                showingSavedBanner = false
            }
        }
    }

    private var bannerView: some View {
        Text(language.text("saved.banner"))
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(
                LinearGradient(
                    colors: [.iconViolet, .iconPink, .iconCoral],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: Capsule()
            )
            .foregroundStyle(.white)
    }
}

private struct MarimbaStudioView: View {
    @Binding var draft: RingtoneDraft
    var onSave: () -> Void

    @StateObject private var audioEngine = RingtoneAudioEngine()
    @StateObject private var historyStore = RingtoneHistoryStore()
    @State private var showingImporter = false
    @State private var selectedSheetPhoto: PhotosPickerItem?
    @State private var selectedVideoAudioPhoto: PhotosPickerItem?
    @State private var selectedBackgroundMedia: [PhotosPickerItem] = []
    @State private var selectedAvatarPhoto: PhotosPickerItem?
    @State private var showingWaveReview = false
    @State private var showingSettings = false
    @State private var showingTrimEditor = false
    @State private var showingCustomizeEditor = false
    @State private var showingExportEditor = false
    @State private var showingHistory = false
    @State private var visualizerSettingsExpanded = true
    @State private var backgroundPreviewImage: UIImage?
    @State private var trimWaveformLevels: [Double] = []
    @State private var isLoadingTrimWaveform = false
    @State private var isImportingFile = false
    @AppStorage("appLanguageCode") private var appLanguageCode = AppLanguage.vietnamese.rawValue

    private let darkCardFill = Color.iconCard
    private let darkCardSelectedFill = Color.iconSelectedCard
    private let darkHairline = Color.iconPink.opacity(0.16)
    private let mutedText = Color.white.opacity(0.58)
    private let screenHorizontalPadding: CGFloat = 20
    private let screenVerticalPadding: CGFloat = 20
    private let sectionSpacing: CGFloat = 24
    private let sheetSectionSpacing: CGFloat = 36
    private let cardSpacing: CGFloat = 16
    private let sheetCardSpacing: CGFloat = 20
    private let sheetGridSpacing: CGFloat = 20

    private var sheetTwoColumnGrid: [GridItem] {
        [
            GridItem(.flexible(minimum: 0), spacing: sheetGridSpacing),
            GridItem(.flexible(minimum: 0), spacing: 0)
        ]
    }

    private var language: AppLanguage {
        AppLanguage.resolve(appLanguageCode)
    }

    private func tr(_ key: String) -> String {
        language.text(key)
    }

    private func tr(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: language.text(key), locale: Locale(identifier: language.rawValue), arguments: arguments)
    }

    private func formatDurationLabel(_ seconds: Double) -> String {
        RingtoneDraft.clockLabel(seconds)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: sectionSpacing) {
                    visualPreviewSection
                    statusSection
                    workflowActionsSection
                    importSection
                    historySection
                }
                .padding(.horizontal, screenHorizontalPadding)
                .padding(.vertical, screenVerticalPadding)
            }
            .background(studioBackground)
            .navigationTitle(tr("app.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.headline)
                    }
                    .accessibilityIdentifier("settingsButton")
                }
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: supportedTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                guard let url = urls.first else { return }
                handleImportedFile(url)
            case .failure:
                audioEngine.stopPreview()
            }
        }
        .onChange(of: selectedSheetPhoto) { _, item in
            guard let item else { return }
            importSheetPhoto(item)
        }
        .onChange(of: selectedVideoAudioPhoto) { _, item in
            guard let item else { return }
            importVideoAudioPhoto(item)
        }
        .onChange(of: selectedBackgroundMedia) { _, items in
            guard !items.isEmpty else { return }
            importBackgroundMedia(items)
        }
        .onChange(of: selectedAvatarPhoto) { _, item in
            guard let item else { return }
            importVisualPhoto(item, kind: .avatar)
        }
        .sheet(isPresented: $showingWaveReview) {
            WaveReviewView(draft: draft, waveformColors: waveformColors)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingSettings) {
            settingsSheet
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingTrimEditor) {
            projectEditorSheet(title: tr("trim.editor.title"), identifier: "trimEditorSheet") {
                trimSection
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingCustomizeEditor) {
            projectEditorSheet(title: tr("customize.editor.title"), identifier: "customizeEditorSheet") {
                styleSection
                remixSection
                visualMediaSection
                visualizerStyleSection
                videoSettingsSection
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingExportEditor) {
            projectEditorSheet(title: tr("export.editor.title"), identifier: "exportEditorSheet") {
                exportSection
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingHistory) {
            projectEditorSheet(title: tr("history.title"), identifier: "historyEditorSheet") {
                historyListSection
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onAppear {
            audioEngine.language = language
        }
        .onChange(of: appLanguageCode) { _, _ in
            audioEngine.language = language
        }
        .task(id: backgroundPreviewIdentity) {
            backgroundPreviewImage = await loadBackgroundPreviewImage()
        }
        .task(id: trimWaveformIdentity) {
            await refreshTrimWaveform()
        }
        .preferredColorScheme(.dark)
    }

    private var settingsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: sheetSectionSpacing) {
                    appInfoSection
                    languageSection
                }
                .padding(.horizontal, screenHorizontalPadding)
                .padding(.top, screenVerticalPadding)
                .padding(.bottom, screenVerticalPadding + 18)
            }
            .background(studioBackground)
            .navigationTitle(tr("settings.title"))
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settingsSheet")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(tr("done")) {
                        showingSettings = false
                    }
                    .accessibilityIdentifier("settingsDoneButton")
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func projectEditorSheet<Content: View>(
        title: String,
        identifier: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: sheetSectionSpacing) {
                    content()
                }
                .padding(.horizontal, screenHorizontalPadding)
                .padding(.top, screenVerticalPadding + 12)
                .padding(.bottom, screenVerticalPadding + 18)
            }
            .background(studioBackground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.iconMidnight.opacity(0.96), for: .navigationBar)
            .accessibilityIdentifier(identifier)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(tr("done")) {
                        showingTrimEditor = false
                        showingCustomizeEditor = false
                        showingExportEditor = false
                        showingHistory = false
                    }
                    .accessibilityIdentifier("editorDoneButton")
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var studioBackground: some View {
        ZStack {
            LinearGradient(
                colors: [.iconMidnight, .iconDeepViolet, .iconBlack],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [.iconPink.opacity(0.34), .clear],
                center: .topTrailing,
                startRadius: 40,
                endRadius: 480
            )

            RadialGradient(
                colors: [.iconViolet.opacity(0.30), .clear],
                center: .bottomLeading,
                startRadius: 40,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
    }

    private var primaryBrandGradient: LinearGradient {
        LinearGradient(
            colors: [.iconViolet, .iconPink, .iconCoral],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private var videoPreviewAspect: CGFloat {
        let size = draft.videoAspectRatio.pixelSize
        return CGFloat(size.width) / CGFloat(size.height)
    }

    private var previewWaveSize: CGFloat {
        switch draft.videoAspectRatio {
        case .portrait:
            return 206
        case .landscape:
            return 132
        case .square:
            return 190
        }
    }

    private var previewVisualizerFrameSize: CGFloat {
        previewWaveSize * 2.1
    }

    private var visualPreviewSection: some View {
        VStack(spacing: 18) {
            visualPreviewCanvas

            VStack(spacing: cardSpacing) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(isImportingFile ? tr("status.importing") : (draft.supportsPreview ? draft.previewTitle(language: language) : tr("no.song.long")))
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(isImportingFile ? tr("status.importing") : (draft.supportsPreview ? tr("selected.ready.detail") : tr("choose.song.prompt")))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.60))
                            .lineLimit(2)
                    }
                }

                Button {
                    audioEngine.togglePreview(for: draft)
                } label: {
                    HStack(spacing: 10) {
                        if audioEngine.isPreparingPreview || isImportingFile {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.small)
                        } else {
                            Image(systemName: audioEngine.isPreviewing ? "pause.fill" : "play.fill")
                        }

                        Text(isImportingFile ? tr("status.importing") : (audioEngine.isPreparingPreview ? tr("preview.loading") : (audioEngine.isPreviewing ? tr("stop.preview") : tr("play.review"))))
                    }
                    .font(.headline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        LinearGradient(
                            colors: [
                                Color.iconViolet.opacity(draft.supportsPreview ? 1.0 : 0.35),
                                Color.iconPink.opacity(draft.supportsPreview ? 1.0 : 0.35),
                                Color.iconCoral.opacity(draft.supportsPreview ? 1.0 : 0.35)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .foregroundStyle(.white)
                }
                .disabled(!draft.supportsPreview || isImportingFile)
                .buttonStyle(.plain)
                .accessibilityIdentifier("mainPreviewPlayButton")

                HStack(spacing: 0) {
                    backgroundPickerButton
                    Divider().background(.white.opacity(0.12))
                    avatarPickerButton
                }
                .frame(height: 82)
                .background(.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .padding(16)
            .background(darkCardFill, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var visualPreviewCanvas: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [.iconViolet.opacity(0.72), .iconPink.opacity(0.44), .iconCoral.opacity(0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    if let image = backgroundPreviewImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .opacity(0.48)
                            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .fill(draft.videoOverlayTint.swiftUIGradient)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .fill(Color.iconBlack.opacity(draft.videoOverlayTint == .none ? 0.10 : 0.20))
                }
                .overlay {
                    decorativeVisualizerBackground
                }
                .overlay {
                    LinearGradient(
                        colors: [.clear, .iconBlack.opacity(0.66)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                }

            VStack {
                HStack {
                    Text(draft.videoAspectRatio.rawValue)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.34), in: Capsule())
                        .foregroundStyle(.white.opacity(0.88))
                    Spacer()
                }
                .padding(14)

                Spacer()

                previewVisualizerStack

                Spacer()

                VStack(spacing: 4) {
                    Text(isImportingFile ? tr("status.importing") : (draft.supportsPreview ? draft.previewTitle(language: language) : tr("no.song")))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(isImportingFile ? tr("status.importing") : (draft.supportsPreview ? tr("selected.ready") : tr("import.prompt")))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
        .aspectRatio(videoPreviewAspect, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .stroke(.white.opacity(0.09), lineWidth: 1)
        }
        .accessibilityIdentifier("mainPreviewCanvas")
    }

    private var previewVisualizerStack: some View {
        TimelineView(.animation) { timeline in
            let phase = audioEngine.isPreviewing ? timeline.date.timeIntervalSinceReferenceDate : 0
            let ringDiameter = previewWaveSize
            let outerDiameter = previewWaveSize * 1.58
            let avatarSize = previewWaveSize * 0.50
            let audioLevel = audioEngine.isPreviewing ? audioEngine.playbackLevel : 0

            ZStack {
                switch draft.visualizerStyle {
                case .circularBars:
                    circularBarsPreview(phase: phase, audioLevel: audioLevel, ringDiameter: ringDiameter, outerDiameter: outerDiameter, avatarSize: avatarSize)
                case .horizontalBars:
                    horizontalBarsPreview(phase: phase, audioLevel: audioLevel, avatarSize: avatarSize)
                case .linearStroke:
                    linearStrokePreview(phase: phase, audioLevel: audioLevel, avatarSize: avatarSize)
                case .concentricRings:
                    concentricRingsPreview(phase: phase, audioLevel: audioLevel, avatarSize: avatarSize)
                case .blob:
                    blobPreview(phase: phase, audioLevel: audioLevel, avatarSize: avatarSize)
                case .mirrorBars:
                    mirrorBarsPreview(phase: phase, audioLevel: audioLevel, avatarSize: avatarSize)
                case .neonTunnel:
                    neonTunnelPreview(phase: phase, audioLevel: audioLevel, avatarSize: avatarSize)
                case .particleOrbit:
                    particleOrbitPreview(phase: phase, audioLevel: audioLevel, ringDiameter: ringDiameter, avatarSize: avatarSize)
                case .spectrumGrid:
                    spectrumGridPreview(phase: phase, audioLevel: audioLevel, avatarSize: avatarSize)
                case .ribbonWave:
                    ribbonWavePreview(phase: phase, audioLevel: audioLevel, avatarSize: avatarSize)
                }
            }
            .frame(width: previewVisualizerFrameSize, height: previewVisualizerFrameSize)
        }
    }

    private func circularBarsPreview(phase: TimeInterval, audioLevel: Double, ringDiameter: CGFloat, outerDiameter: CGFloat, avatarSize: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(
                    AngularGradient(colors: waveformColors + waveformColors.prefix(1), center: .center),
                    style: StrokeStyle(lineWidth: max(5, previewWaveSize * 0.034), lineCap: .round, dash: [2, max(7, previewWaveSize * 0.045)])
                )
                .frame(width: ringDiameter, height: ringDiameter)
                .scaleEffect(1 + liveWaveBoost(level: audioLevel) * 0.070)
                .rotationEffect(.degrees(audioEngine.isPreviewing ? phase * 18 : 0))

            concentricBars(phase: phase, audioLevel: audioLevel, diameter: outerDiameter)
            avatarPreview(size: avatarSize * (1 + CGFloat(liveWaveBoost(level: audioLevel)) * 0.035))
        }
    }

    private func horizontalBarsPreview(phase: TimeInterval, audioLevel: Double, avatarSize: CGFloat) -> some View {
        VStack(spacing: 22) {
            avatarPreview(size: avatarSize * (1 + CGFloat(liveWaveBoost(level: audioLevel)) * 0.035))
            HStack(alignment: .center, spacing: 5) {
                ForEach(0..<46, id: \.self) { index in
                    let pulse = liveWavePulse(index: index, phase: phase, level: audioLevel)
                    Capsule()
                        .fill(waveformColors[index % waveformColors.count])
                        .frame(width: 4, height: CGFloat(12 + pulse * 124) * (0.66 + waveformProgress * 0.32))
                        .opacity(audioEngine.isPreviewing ? 0.95 : 0.62)
                }
            }
            .frame(height: 132)
        }
    }

    private func linearStrokePreview(phase: TimeInterval, audioLevel: Double, avatarSize: CGFloat) -> some View {
        VStack(spacing: 24) {
            avatarPreview(size: avatarSize * (1 + CGFloat(liveWaveBoost(level: audioLevel)) * 0.035))
            Canvas { context, size in
                var path = Path()
                let points = 64
                let amplitude = CGFloat(0.10 + liveWaveBoost(level: audioLevel) * 0.34) * waveformProgress
                for index in 0..<points {
                    let x = size.width * CGFloat(index) / CGFloat(points - 1)
                    let wave = sin(phase * 3.2 + Double(index) * 0.32)
                    let y = size.height * (0.5 - CGFloat(wave) * amplitude)
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                context.stroke(path, with: .color(waveformColors.first ?? .iconCyan), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            }
            .frame(width: previewVisualizerFrameSize * 0.76, height: 112)
            .opacity(audioEngine.isPreviewing ? 1 : 0.68)
        }
    }

    private func concentricRingsPreview(phase: TimeInterval, audioLevel: Double, avatarSize: CGFloat) -> some View {
        ZStack {
            ForEach(0..<5, id: \.self) { index in
                let pulse = liveWaveBoost(level: audioLevel)
                Circle()
                    .stroke(waveformColors[index % waveformColors.count].opacity(0.40 + Double(index) * 0.08), lineWidth: CGFloat(3 + index))
                    .frame(width: avatarSize * CGFloat(1.45 + Double(index) * 0.46 + pulse * 0.24), height: avatarSize * CGFloat(1.45 + Double(index) * 0.46 + pulse * 0.24))
                    .blur(radius: index == 4 ? 1.6 : 0)
            }
            avatarPreview(size: avatarSize * (1.04 + CGFloat(liveWaveBoost(level: audioLevel)) * 0.035))
        }
    }

    private func blobPreview(phase: TimeInterval, audioLevel: Double, avatarSize: CGFloat) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { index in
                let boost = liveWaveBoost(level: audioLevel)
                Circle()
                    .fill(waveformColors[index % waveformColors.count].opacity(0.24))
                    .frame(width: avatarSize * CGFloat(1.8 + Double(index) * 0.45), height: avatarSize * CGFloat(1.55 + Double(index) * 0.35))
                    .scaleEffect(x: 1 + CGFloat(boost) * 0.18, y: 1 - CGFloat(boost) * 0.10)
                    .rotationEffect(.degrees(Double(index) * 24 + (audioEngine.isPreviewing ? phase * 10 : 0)))
                    .blur(radius: 7)
            }
            avatarPreview(size: avatarSize * (1.08 + CGFloat(liveWaveBoost(level: audioLevel)) * 0.04))
        }
    }

    private func mirrorBarsPreview(phase: TimeInterval, audioLevel: Double, avatarSize: CGFloat) -> some View {
        HStack(spacing: 18) {
            mirrorBarWing(phase: phase, audioLevel: audioLevel, flipped: true)
            avatarPreview(size: avatarSize * (1.06 + CGFloat(liveWaveBoost(level: audioLevel)) * 0.04))
            mirrorBarWing(phase: phase, audioLevel: audioLevel, flipped: false)
        }
    }

    private func mirrorBarWing(phase: TimeInterval, audioLevel: Double, flipped: Bool) -> some View {
        HStack(alignment: .center, spacing: 5) {
            ForEach(0..<18, id: \.self) { index in
                let visualIndex = flipped ? 17 - index : index
                let pulse = liveWavePulse(index: visualIndex, phase: phase, level: audioLevel)
                Capsule()
                    .fill(waveformColors[visualIndex % waveformColors.count])
                    .frame(width: 4, height: CGFloat(18 + pulse * 116))
            }
        }
        .frame(width: previewVisualizerFrameSize * 0.30, height: 148)
    }

    private func neonTunnelPreview(phase: TimeInterval, audioLevel: Double, avatarSize: CGFloat) -> some View {
        ZStack {
            ForEach(0..<8, id: \.self) { index in
                let boost = liveWaveBoost(level: audioLevel)
                let scale = CGFloat(0.44 + Double(index) * 0.105 + boost * 0.055)
                Circle()
                    .stroke(waveformColors[index % waveformColors.count].opacity(0.22 + Double(index) * 0.065), lineWidth: CGFloat(2 + index / 2))
                    .frame(width: previewVisualizerFrameSize * scale, height: previewVisualizerFrameSize * scale)
                    .rotationEffect(.degrees(Double(index) * 8 + (audioEngine.isPreviewing ? phase * 7 : 0)))
                    .blur(radius: index == 0 ? 0 : 0.4)
            }
            avatarPreview(size: avatarSize * (1.02 + CGFloat(liveWaveBoost(level: audioLevel)) * 0.045))
        }
    }

    private func particleOrbitPreview(phase: TimeInterval, audioLevel: Double, ringDiameter: CGFloat, avatarSize: CGFloat) -> some View {
        ZStack {
            ForEach(0..<56, id: \.self) { index in
                let pulse = liveWavePulse(index: index, phase: phase, level: audioLevel)
                let angle = Double(index) * .pi * 2 / 56 + (audioEngine.isPreviewing ? phase * 0.85 : 0)
                let radius = ringDiameter * CGFloat(0.56 + pulse * 0.18)
                Circle()
                    .fill(waveformColors[index % waveformColors.count])
                    .frame(width: CGFloat(4 + pulse * 10), height: CGFloat(4 + pulse * 10))
                    .offset(x: CGFloat(cos(angle)) * radius, y: CGFloat(sin(angle)) * radius)
                    .opacity(0.58 + pulse * 0.34)
            }
            avatarPreview(size: avatarSize * (1.04 + CGFloat(liveWaveBoost(level: audioLevel)) * 0.035))
        }
    }

    private func spectrumGridPreview(phase: TimeInterval, audioLevel: Double, avatarSize: CGFloat) -> some View {
        VStack(spacing: 20) {
            avatarPreview(size: avatarSize * 0.92)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(11), spacing: 7), count: 13), spacing: 7) {
                ForEach(0..<52, id: \.self) { index in
                    let pulse = liveWavePulse(index: index, phase: phase, level: audioLevel)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(waveformColors[index % waveformColors.count].opacity(0.18 + pulse * 0.76))
                        .frame(width: 11, height: 11)
                        .scaleEffect(0.72 + CGFloat(pulse) * 0.62)
                }
            }
        }
    }

    private func ribbonWavePreview(phase: TimeInterval, audioLevel: Double, avatarSize: CGFloat) -> some View {
        let avatarScale = 1.0 + CGFloat(liveWaveBoost(level: audioLevel)) * 0.035

        return VStack(spacing: 20) {
            avatarPreview(size: avatarSize * avatarScale)
            ribbonWaveCanvas(phase: phase, audioLevel: audioLevel)
                .frame(width: previewVisualizerFrameSize * 0.82, height: 120)
        }
    }

    private func ribbonWaveCanvas(phase: TimeInterval, audioLevel: Double) -> some View {
        let colors = waveformColors

        return Canvas { context, size in
            drawRibbonPreview(context: &context, size: size, phase: phase, audioLevel: audioLevel, colors: colors)
        }
    }

    private var decorativeVisualizerBackground: some View {
        ZStack {
            RadialGradient(
                colors: [Color.iconCyan.opacity(0.20), .clear],
                center: .center,
                startRadius: 4,
                endRadius: 120
            )
            .frame(width: 240, height: 240)
            .offset(x: -118, y: -96)

            RadialGradient(
                colors: [Color.iconPink.opacity(0.24), .clear],
                center: .center,
                startRadius: 4,
                endRadius: 110
            )
            .frame(width: 220, height: 220)
            .offset(x: 145, y: -126)

            RadialGradient(
                colors: [Color.iconViolet.opacity(0.18), .clear],
                center: .center,
                startRadius: 4,
                endRadius: 130
            )
            .frame(width: 260, height: 260)
            .offset(x: -170, y: 155)
        }
        .allowsHitTesting(false)
    }

    private func drawRibbonPreview(
        context: inout GraphicsContext,
        size: CGSize,
        phase: TimeInterval,
        audioLevel: Double,
        colors: [Color]
    ) {
        let points = 72
        let boost = liveWaveBoost(level: audioLevel)
        for layer in 0..<4 {
            var path = Path()
            let layerOffset = CGFloat(layer - 1) * size.height * 0.12
            let amplitude = size.height * CGFloat(0.12 + boost * 0.19)
            for index in 0..<points {
                let x = size.width * CGFloat(index) / CGFloat(points - 1)
                let wave = sin(phase * (2.4 + Double(layer) * 0.35) + Double(index) * 0.24 + Double(layer))
                let y = size.height * 0.5 + layerOffset - CGFloat(wave) * amplitude
                if index == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            let color = colors[layer % colors.count].opacity(0.48 + Double(layer) * 0.12)
            let stroke = StrokeStyle(lineWidth: CGFloat(4 + layer), lineCap: .round, lineJoin: .round)
            context.stroke(path, with: .color(color), style: stroke)
        }
    }

    private func concentricBars(phase: TimeInterval, audioLevel: Double, diameter: CGFloat) -> some View {
        ZStack {
            ForEach(0..<44, id: \.self) { index in
                let pulse = liveWavePulse(index: index, phase: phase, level: audioLevel)
                Capsule()
                    .fill(waveformColors[index % waveformColors.count])
                    .frame(
                        width: max(4, diameter * 0.018),
                        height: diameter * CGFloat(0.07 + pulse * 0.22) * (0.65 + waveformProgress * 0.55)
                    )
                    .offset(y: -diameter / 2)
                    .rotationEffect(.degrees(Double(index) * 360 / 44))
                    .opacity(audioEngine.isPreviewing ? 0.96 : 0.62)
            }
        }
        .frame(width: diameter, height: diameter)
    }

    private func liveWavePulse(index: Int, phase: TimeInterval, level: Double) -> Double {
        guard audioEngine.isPreviewing else {
            return 0.35 + Double(index % 7) * 0.05
        }
        let ripple = 0.38 + 0.62 * abs(sin(phase * 4.2 + Double(index) * 0.41))
        let emphasis = pow(min(max(level, 0), 1), 0.72)
        return 0.10 + emphasis * 0.92 * ripple
    }

    private func liveWaveBoost(level: Double) -> Double {
        guard audioEngine.isPreviewing else { return 0.25 }
        return 0.18 + pow(min(max(level, 0), 1), 0.65) * 0.95
    }

    private func avatarPreview(size: CGFloat = 148) -> some View {
        let rotationDegrees = draft.rotatesAvatar && audioEngine.isPreviewing
            ? audioEngine.playbackElapsed * 22
            : 0
        let breathScale = audioEngine.isPreviewing
            ? 1 + CGFloat(liveWaveBoost(level: audioEngine.playbackLevel)) * 0.035
            : 1.0

        return ZStack {
            if let url = draft.avatarImageURL, let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size * 0.93, height: size * 0.93)
                    .clipShape(Circle())
                    .rotationEffect(.degrees(rotationDegrees))
            } else {
                Circle()
                    .fill(.black.opacity(0.32))
                    .frame(width: size, height: size)
                    .shadow(color: .black.opacity(0.28), radius: 20, y: 10)

                Image(systemName: "music.note")
                        .font(.system(size: size * 0.36, weight: .bold))
                        .foregroundStyle(.white.opacity(0.92))
                        .rotationEffect(.degrees(rotationDegrees))
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(breathScale)
    }

    private enum MediaThumbnailShape {
        case rounded
        case circle
    }

    private var avatarThumbnailImage: UIImage? {
        draft.avatarImageURL.flatMap { UIImage(contentsOfFile: $0.path) }
    }

    private var backgroundMediaBadgeText: String? {
        draft.backgroundMedia.count > 1 ? "\(draft.backgroundMedia.count)" : nil
    }

    private var backgroundMediaBadgeIcon: String? {
        guard backgroundMediaBadgeText == nil, draft.backgroundMedia.first?.kind == .video else {
            return nil
        }
        return "video.fill"
    }

    private func mediaThumbnail(
        image: UIImage?,
        fallbackSystemImage: String,
        shape: MediaThumbnailShape = .rounded,
        badgeText: String? = nil,
        badgeSystemImage: String? = nil
    ) -> some View {
        ZStack(alignment: .bottomTrailing) {
            if shape == .circle {
                mediaThumbnailContent(image: image, fallbackSystemImage: fallbackSystemImage)
                    .clipShape(Circle())
            } else {
                mediaThumbnailContent(image: image, fallbackSystemImage: fallbackSystemImage)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if let badgeText {
                Text(badgeText)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(Color.iconPink.opacity(0.95), in: Capsule())
                    .offset(x: 6, y: 6)
            } else if let badgeSystemImage {
                Image(systemName: badgeSystemImage)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(Color.iconPink.opacity(0.95), in: Circle())
                    .offset(x: 6, y: 6)
            }
        }
        .frame(width: 44, height: 44)
    }

    private func mediaThumbnailContent(image: UIImage?, fallbackSystemImage: String) -> some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
            } else {
                Image(systemName: fallbackSystemImage)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.iconCyan)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.12))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(image == nil ? 0 : 0.16), lineWidth: 1)
        }
    }

    private var backgroundPickerButton: some View {
        PhotosPicker(
            selection: $selectedBackgroundMedia,
            maxSelectionCount: 12,
            matching: .any(of: [.images, .videos])
        ) {
            VStack(spacing: 8) {
                mediaThumbnail(
                    image: backgroundPreviewImage,
                    fallbackSystemImage: "photo.stack.fill",
                    badgeText: backgroundMediaBadgeText,
                    badgeSystemImage: backgroundMediaBadgeIcon
                )
                Text(tr("background"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.72))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private var avatarPickerButton: some View {
        PhotosPicker(selection: $selectedAvatarPhoto, matching: .images) {
            VStack(spacing: 8) {
                mediaThumbnail(
                    image: avatarThumbnailImage,
                    fallbackSystemImage: "person.crop.circle.fill",
                    shape: .circle
                )
                Text(tr("avatar"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.72))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private var workflowActionsSection: some View {
        LazyVGrid(columns: sheetTwoColumnGrid, spacing: sheetGridSpacing) {
            workflowActionCard(
                title: tr("action.trim"),
                subtitle: draft.trimDescription(language: language),
                icon: "scissors",
                isEnabled: draft.supportsPreview,
                accessibilityIdentifier: "workflowTrimButton"
            ) {
                showingTrimEditor = true
            }

            workflowActionCard(
                title: tr("action.customize"),
                subtitle: tr("action.customize.subtitle"),
                icon: "paintpalette.fill",
                isEnabled: draft.supportsPreview,
                accessibilityIdentifier: "workflowCustomizeButton"
            ) {
                showingCustomizeEditor = true
            }

            workflowActionCard(
                title: tr("action.export"),
                subtitle: draft.exportFormat.rawValue,
                icon: "square.and.arrow.up.fill",
                isEnabled: draft.supportsExport,
                accessibilityIdentifier: "workflowExportButton"
            ) {
                showingExportEditor = true
            }

            workflowActionCard(
                title: tr("history.title"),
                subtitle: tr("history.count", historyStore.items.count),
                icon: "clock.arrow.circlepath",
                isEnabled: true,
                accessibilityIdentifier: "workflowHistoryButton"
            ) {
                showingHistory = true
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func workflowActionCard(
        title: String,
        subtitle: String,
        icon: String,
        isEnabled: Bool,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.headline.weight(.bold))
                    .frame(width: 38, height: 38)
                    .background(
                        LinearGradient(
                            colors: [
                                Color.iconViolet.opacity(isEnabled ? 0.95 : 0.22),
                                Color.iconPink.opacity(isEnabled ? 0.92 : 0.22)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                    .foregroundStyle(.white.opacity(isEnabled ? 0.96 : 0.38))

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white.opacity(isEnabled ? 0.94 : 0.42))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(isEnabled ? 0.56 : 0.30))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            .background(isEnabled ? darkCardFill : Color.iconCard.opacity(0.48), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(.white.opacity(isEnabled ? 0.08 : 0.04), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if isImportingFile {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                }

                Text(isImportingFile ? tr("status.importing") : audioEngine.statusMessage)
                    .font(.subheadline.weight(.semibold))
            }

            if let error = audioEngine.exportError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .foregroundStyle(.white.opacity(0.9))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(darkCardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var importSection: some View {
        VStack(alignment: .leading, spacing: cardSpacing) {
            sectionTitle(tr("import.file"), icon: "tray.and.arrow.down")

            Button {
                showingImporter = true
            } label: {
                HStack(spacing: 10) {
                    if isImportingFile {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                    } else {
                        Image(systemName: "folder")
                    }

                    Text(isImportingFile ? tr("status.importing") : tr("browse.files"))
                }
                    .font(.headline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(isImportingFile)
            .accessibilityIdentifier("browseFilesButton")

            PhotosPicker(selection: $selectedVideoAudioPhoto, matching: .videos) {
                Label(tr("choose.video.audio.photos"), systemImage: "video.badge.waveform")
                    .font(.headline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .buttonStyle(.plain)
            .disabled(isImportingFile)
            .accessibilityIdentifier("chooseVideoAudioPhotoButton")

            PhotosPicker(selection: $selectedSheetPhoto, matching: .images) {
                Label(tr("choose.sheet.photos"), systemImage: "photo.on.rectangle")
                    .font(.headline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .buttonStyle(.plain)
            .disabled(isImportingFile)
            .accessibilityIdentifier("chooseSheetPhotoButton")

            VStack(alignment: .leading, spacing: 8) {
                Text(importSummaryText)
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.92))

                Text(tr("import.help"))
                    .font(.caption)
                    .foregroundStyle(mutedText)

                if let wavePreset = draft.wavePreset {
                    Label(wavePreset.summary, systemImage: "waveform.path.ecg")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                }
            }
            .padding(14)
            .background(darkCardFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if draft.supportsPreview {
                detectedInputCard
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    @ViewBuilder
    private var historySection: some View {
        if !historyStore.items.isEmpty {
            VStack(alignment: .leading, spacing: cardSpacing) {
                HStack {
                    sectionTitle(tr("history.recent"), icon: "clock.arrow.circlepath")
                    Spacer()
                    Button(tr("history.viewAll")) {
                        showingHistory = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.iconCyan)
                }

                VStack(spacing: 10) {
                    ForEach(historyStore.items.prefix(3)) { item in
                        historyRow(item, compact: true)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
    }

    private var historyListSection: some View {
        VStack(alignment: .leading, spacing: cardSpacing) {
            if historyStore.items.isEmpty {
                Text(tr("history.empty"))
                    .font(.subheadline)
                    .foregroundStyle(mutedText)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(darkCardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            } else {
                ForEach(historyStore.items) { item in
                    historyRow(item, compact: false)
                }

                Button(role: .destructive) {
                    historyStore.clear()
                } label: {
                    Text(tr("history.clear"))
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func historyRow(_ item: RingtoneHistoryItem, compact: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: historyIcon(for: item))
                .font(.headline.weight(.bold))
                .frame(width: 42, height: 42)
                .background(
                    LinearGradient(
                        colors: [.iconViolet.opacity(0.92), .iconPink.opacity(0.82)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .foregroundStyle(.white)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.fileName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Text(historySubtitle(for: item))
                    .font(.caption)
                    .foregroundStyle(mutedText)
                    .lineLimit(compact ? 1 : 2)
            }

            Spacer()

            if let outputURL = item.outputURL, FileManager.default.fileExists(atPath: outputURL.path) {
                ShareLink(item: outputURL) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(width: 34, height: 34)
                        .background(.white.opacity(0.08), in: Circle())
                }
            }

            Button {
                restoreHistoryItem(item)
            } label: {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.iconCyan)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(darkCardFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func historyIcon(for item: RingtoneHistoryItem) -> String {
        switch item.kind {
        case .imported:
            return item.inputType.icon
        case .audioExport:
            return "music.note"
        case .videoExport:
            return "video.fill"
        }
    }

    private func historySubtitle(for item: RingtoneHistoryItem) -> String {
        let dateText = item.createdAt.formatted(date: .abbreviated, time: .shortened)
        let durationText = item.duration.map { " • \(formatDurationLabel($0))" } ?? ""
        return "\(historyKindTitle(for: item))\(durationText) • \(dateText)"
    }

    private func historyKindTitle(for item: RingtoneHistoryItem) -> String {
        switch item.kind {
        case .imported:
            return tr("history.kind.import")
        case .audioExport:
            return tr("history.kind.audio")
        case .videoExport:
            return tr("history.kind.video")
        }
    }

    private var detectedInputCard: some View {
        HStack(spacing: 14) {
            Image(systemName: draft.inputType.icon)
                .font(.title3)
                .frame(width: 42, height: 42)
                .background(primaryBrandGradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(.white)

            VStack(alignment: .leading, spacing: 4) {
                Text(tr("selected.song"))
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.92))
                Text(tr("selected.ready.detail"))
                    .font(.caption)
                    .foregroundStyle(mutedText)
            }

            Spacer()

            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.iconCyan)
        }
        .padding(14)
        .background(darkCardFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityIdentifier("detectedInputCard")
    }

    private var trimSection: some View {
        VStack(alignment: .leading, spacing: cardSpacing) {
            sectionTitle(draft.useFullDuration ? tr("trim.full.song") : tr("trim.segment"), icon: "scissors")

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(draft.useFullDuration ? tr("trim.full.badge") : formatDurationLabel(draft.trimDuration))
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.94))
                    Text(draft.useFullDuration ? tr("full.song.help") : tr("trim.help"))
                        .font(.subheadline)
                        .foregroundStyle(mutedText)
                }

                Spacer()

                Text(draft.trimDescription(language: language))
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.white.opacity(0.10), in: Capsule())
                    .foregroundStyle(.white.opacity(0.88))
            }

            Toggle(isOn: $draft.useFullDuration) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("trim.use.full"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.90))
                    Text(tr("trim.use.full.help"))
                        .font(.caption)
                        .foregroundStyle(mutedText)
                }
            }
            .tint(.iconPink)
            .onChange(of: draft.useFullDuration) { _, useFull in
                if useFull, let importedDuration = draft.sanitizedImportedDuration {
                    draft.trimStart = 0
                    draft.trimDuration = importedDuration
                } else if !useFull, let importedDuration = draft.sanitizedImportedDuration {
                    draft.trimDuration = min(max(min(draft.trimDuration, 30), 0.5), importedDuration)
                }
                draft.alignTrimWindow()
            }

            introTimingControls

            if !draft.useFullDuration {
                if let importedDuration = draft.sanitizedImportedDuration {
                    IntroTrimTimeline(
                        trimStart: $draft.trimStart,
                        trimDuration: $draft.trimDuration,
                        totalDuration: importedDuration,
                        waveformLevels: trimWaveformLevels,
                        isWaveformLoading: isLoadingTrimWaveform,
                        playbackProgress: audioEngine.playbackProgress,
                        playbackElapsed: audioEngine.playbackElapsed,
                        playbackTimelinePosition: audioEngine.playbackTimelinePosition,
                        playbackRangeStart: audioEngine.trimPlaybackStart,
                        playbackRangeDuration: audioEngine.trimPlaybackDuration,
                        isPlayingSelection: audioEngine.isPreviewingTrimSegment,
                        rangeText: draft.trimRangeSummary,
                        selectedText: tr("selected.segment"),
                        waveformText: tr("waveform.energy"),
                        helpText: tr("trim.drag.help")
                    ) {
                        draft.alignTrimWindow()
                    }
                    .accessibilityIdentifier("introTrimTimeline")

                    Button {
                        audioEngine.toggleTrimSegmentPreview(for: draft)
                    } label: {
                        Label(
                            audioEngine.isPreparingPreview ? tr("preview.loading") : (audioEngine.isPreviewing ? tr("stop.preview") : tr("preview.cut")),
                            systemImage: audioEngine.isPreparingPreview ? "hourglass" : (audioEngine.isPreviewing ? "pause.fill" : "play.fill")
                        )
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(primaryBrandGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(isImportingFile)
                .accessibilityIdentifier("previewTrimSegmentButton")
                } else {
                    Slider(value: $draft.trimDuration, in: 0.5...max(draft.sanitizedImportedDuration ?? 1, 0.5), step: 0.5)
                        .tint(.iconPink)
                        .accessibilityIdentifier("trimSlider")
                        .onChange(of: draft.trimDuration) { _, _ in
                            draft.alignTrimWindow()
                        }
                }
            }

            if draft.hasAdjustableTrimStart && draft.useFullDuration {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(tr("start"))
                        Spacer()
                        Text(formatDurationLabel(draft.trimStart))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(mutedText)

                    Slider(value: $draft.trimStart, in: 0...draft.maxTrimStart, step: 1)
                        .tint(.iconCyan)
                        .accessibilityIdentifier("trimStartSlider")
                        .onChange(of: draft.trimStart) { _, _ in
                            draft.alignTrimWindow()
                        }
                }
            }

            if let importedDuration = draft.sanitizedImportedDuration {
                Text(draft.useFullDuration ? tr("full.duration", formatDurationLabel(importedDuration)) : tr("file.duration", formatDurationLabel(importedDuration), draft.trimRangeSummary))
                    .font(.caption)
                    .foregroundStyle(mutedText)
            }

            if !draft.useFullDuration {
                HStack {
                    Text(formatDurationLabel(0))
                    Spacer()
                    Text(formatDurationLabel(draft.sanitizedImportedDuration ?? 0))
                }
                .font(.caption)
                .foregroundStyle(mutedText)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(darkCardFill, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    @ViewBuilder
    private var introTimingControls: some View {
        if draft.supportsIntroCustomization {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.headline)
                        .frame(width: 34, height: 34)
                        .background(Color.iconPink.opacity(0.20), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .foregroundStyle(Color.iconPink.opacity(0.95))

                    VStack(alignment: .leading, spacing: 5) {
                        Text(tr("intro.toggle.title"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white.opacity(0.94))
                        Text(draft.usesIntro ? (draft.useCustomIntroDuration ? tr("intro.manual.help") : tr("intro.auto.help")) : tr("intro.disabled.help"))
                            .font(.caption)
                            .foregroundStyle(mutedText)
                    }

                    Spacer()

                    Toggle("", isOn: $draft.usesIntro)
                        .labelsHidden()
                        .tint(.iconPink)
                        .accessibilityIdentifier("usesIntroToggle")
                }

                if draft.usesIntro {
                    Toggle(isOn: $draft.useCustomIntroDuration) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr("intro.manual.toggle"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.90))
                            Text(tr("intro.manual.toggle.help"))
                                .font(.caption)
                                .foregroundStyle(mutedText)
                        }
                    }
                    .tint(.iconCyan)
                    .accessibilityIdentifier("customIntroToggle")
                }

                if draft.usesIntro && draft.useCustomIntroDuration {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(tr("intro.length"))
                            Spacer()
                            Text(String(format: "%.2fs", draft.sanitizedCustomIntroDuration))
                                .font(.caption.monospacedDigit().weight(.bold))
                                .foregroundStyle(.white.opacity(0.90))
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(mutedText)

                        Slider(value: $draft.customIntroDuration, in: 0.4...8.0, step: 0.05)
                            .tint(.iconCyan)
                            .accessibilityIdentifier("customIntroDurationSlider")
                    }
                    .padding(12)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                Button {
                    audioEngine.togglePreview(for: draft)
                } label: {
                    Label(
                        audioEngine.isPreparingPreview ? tr("preview.loading") : (audioEngine.isPreviewing ? tr("stop.preview") : (draft.usesIntro ? tr("intro.preview") : tr("play.review"))),
                        systemImage: audioEngine.isPreparingPreview ? "hourglass" : (audioEngine.isPreviewing ? "pause.fill" : "play.fill")
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(primaryBrandGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(isImportingFile || draft.importedFileURL == nil || audioEngine.isPreparingPreview)
                .accessibilityIdentifier("previewIntroButton")
            }
            .padding(14)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private var importSummaryText: String {
        guard draft.importedFileURL != nil else {
            return tr("no.song")
        }

        if let importedDuration = draft.sanitizedImportedDuration {
            return tr("selected.duration", Int(importedDuration.rounded()))
        }

        return tr("selected.song")
    }

    private var languageSection: some View {
        VStack(alignment: .leading, spacing: sheetCardSpacing) {
            sectionTitle(tr("settings.language"), icon: "globe")

            Picker(tr("settings.language"), selection: $appLanguageCode) {
                ForEach(AppLanguage.allCases) { language in
                    Text(language.displayName).tag(language.rawValue)
                }
            }
            .pickerStyle(.menu)
            .tint(.white.opacity(0.88))
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(darkCardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var appInfoSection: some View {
        VStack(alignment: .leading, spacing: sheetCardSpacing) {
            sectionTitle(tr("settings.app.info"), icon: "info.circle.fill")

            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(primaryBrandGradient)
                        .shadow(color: Color.iconPink.opacity(0.28), radius: 16, y: 8)

                    Image(systemName: "waveform")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 5) {
                    Text(appDisplayName)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(1)

                    Text(tr("settings.version", appVersionText))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(mutedText)
                }

                Spacer()
            }
            .padding(16)
            .background(darkCardFill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(.white.opacity(0.07), lineWidth: 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var appDisplayName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? tr("app.title")
    }

    private var appVersionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        guard let build, !build.isEmpty, build != version else {
            return version
        }
        return "\(version) (\(build))"
    }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: sheetCardSpacing) {
            sectionTitle(tr("choose.style"), icon: "music.note.list")

            LazyVGrid(columns: sheetTwoColumnGrid, spacing: sheetGridSpacing) {
                ForEach(MarimbaStyle.allCases) { style in
                    Button {
                        draft.style = style
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(style.displayName(language: language))
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(.white.opacity(0.94))
                                Spacer()
                                if draft.style == style {
                                    Image(systemName: "sparkles")
                                        .foregroundStyle(Color.iconCyan)
                                }
                            }

                            Text(style.description(language: language))
                                .font(.caption)
                                .foregroundStyle(mutedText)
                                .multilineTextAlignment(.leading)

                            Text(style.accent(language: language))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.white.opacity(0.10), in: Capsule())
                                .foregroundStyle(.white.opacity(0.78))
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
                        .background(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(draft.style == style ? darkCardSelectedFill : darkCardFill)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("style_\(style.rawValue)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var remixSection: some View {
        VStack(alignment: .leading, spacing: sheetCardSpacing) {
            sectionTitle(tr("remix"), icon: "slider.horizontal.3")

            if draft.inputType == .midi || draft.inputType == .sheet {
                LazyVGrid(columns: sheetTwoColumnGrid, spacing: sheetGridSpacing) {
                    ForEach(MIDIRemixMode.allCases) { mode in
                        Button {
                            draft.remixMode = mode
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(mode.displayName(language: language))
                                        .font(.headline.weight(.bold))
                                        .foregroundStyle(.white.opacity(0.94))
                                    Spacer()
                                    if draft.remixMode == mode {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.iconCyan)
                                    }
                                }

                                Text(mode.description(language: language))
                                    .font(.caption)
                                    .foregroundStyle(mutedText)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
                            .background(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(draft.remixMode == mode ? darkCardSelectedFill : darkCardFill)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("remix_\(mode.rawValue)")
                    }
                }

                Text(tr("remix.midi.help"))
                    .font(.caption)
                    .foregroundStyle(mutedText)
            } else {
                Text(tr("remix.unavailable"))
                    .font(.caption)
                    .foregroundStyle(mutedText)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(darkCardFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var visualMediaSection: some View {
        VStack(alignment: .leading, spacing: sheetCardSpacing) {
            sectionTitle(tr("visual.media"), icon: "photo.on.rectangle.angled")

            HStack(spacing: 0) {
                backgroundPickerButton
                Rectangle()
                    .fill(darkHairline)
                    .frame(width: 1)
                avatarPickerButton
            }
            .frame(height: 92)
            .background(darkCardFill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))

            Text(tr("visual.media.help"))
                .font(.caption)
                .foregroundStyle(mutedText)

            Toggle(isOn: $draft.rotatesAvatar) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("avatar.rotate"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white.opacity(0.92))
                    Text(tr("avatar.rotate.help"))
                        .font(.caption)
                        .foregroundStyle(mutedText)
                }
            }
            .tint(.iconPink)
            .padding(14)
            .background(darkCardFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityIdentifier("rotateAvatarToggle")

            VStack(alignment: .leading, spacing: cardSpacing) {
                Text(tr("video.overlay.tint"))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.92))

                LazyVGrid(columns: sheetTwoColumnGrid, spacing: sheetGridSpacing) {
                    ForEach(VideoOverlayTint.allCases) { tint in
                        Button {
                            draft.videoOverlayTint = tint
                        } label: {
                            HStack(spacing: 10) {
                                overlayTintSwatch(tint)
                                Text(tint.displayName(language: language))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.90))
                                    .lineLimit(1)
                                Spacer()
                                if draft.videoOverlayTint == tint {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.iconCyan)
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(draft.videoOverlayTint == tint ? darkCardSelectedFill : darkCardFill)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(draft.videoOverlayTint == tint ? Color.iconPink.opacity(0.62) : .white.opacity(0.06), lineWidth: 1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func overlayTintSwatch(_ tint: VideoOverlayTint) -> some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(tint.swatchGradient)
            .frame(width: 46, height: 28)
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(.white.opacity(0.18), lineWidth: 1)
            }
    }

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: sheetCardSpacing) {
            sectionTitle(tr("export.title"), icon: "square.and.arrow.up")

            Picker(tr("format"), selection: $draft.exportFormat) {
                ForEach(ExportFormat.allCases) { format in
                    Text(format.rawValue).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("exportFormatPicker")

            Text(draft.exportFormat.helperText(language: language))
                .font(.caption)
                .foregroundStyle(mutedText)

            Text(draft.exportSupportMessage(language: language))
                .font(.caption)
                .foregroundStyle(draft.supportsSelectedExportFormat ? mutedText : Color.iconCoral)

            VStack(spacing: 12) {
                loadingActionButton(
                    title: tr("export.action", draft.exportFormat.rawValue),
                    loadingTitle: tr("export.audio.loading"),
                    icon: "arrow.down.circle.fill",
                    prominent: true,
                    isLoading: audioEngine.isExportingAudio
                ) {
                    Task {
                        await audioEngine.exportAudio(for: draft)
                        if let exportedURL = audioEngine.exportedURL {
                            historyStore.addExportedDraft(draft, outputURL: exportedURL, kind: .audioExport)
                        }
                    }
                }
                .disabled(!draft.canExport || audioEngine.isExportingAudio || audioEngine.isExportingVideo)

                loadingActionButton(
                    title: tr("create.video"),
                    loadingTitle: tr("video.export.loading"),
                    icon: "video.fill",
                    prominent: true,
                    isLoading: audioEngine.isExportingVideo
                ) {
                    Task {
                        await audioEngine.exportVideo(for: draft)
                        if let exportedURL = audioEngine.exportedURL {
                            historyStore.addExportedDraft(draft, outputURL: exportedURL, kind: .videoExport)
                        }
                    }
                }
                .disabled(!draft.canExport || audioEngine.isExportingAudio || audioEngine.isExportingVideo)

                if audioEngine.isExportingVideo {
                    exportLoadingCard(
                        title: tr("video.export.loading"),
                        subtitle: audioEngine.statusMessage
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let exportedURL = audioEngine.exportedURL {
                    ShareLink(item: exportedURL) {
                        Label(tr("share.exported"), systemImage: "square.and.arrow.up")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                }

                actionButton(tr("save.draft"), icon: "bookmark.fill", prominent: false) {
                    draft.isSaved = true
                    historyStore.addImportedDraft(draft)
                    onSave()
                }
            }

            Text(tr("output", draft.exportFileName))
                .font(.footnote.weight(.medium))
                .foregroundStyle(mutedText)
            if let exportedURL = audioEngine.exportedURL {
                Text(tr("exported", exportedURL.lastPathComponent))
                    .font(.caption)
                    .foregroundStyle(mutedText)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(darkCardFill, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var videoSettingsSection: some View {
        VStack(alignment: .leading, spacing: sheetCardSpacing) {
            sectionTitle(tr("video.settings"), icon: "video.badge.waveform")

            VStack(spacing: 0) {
                settingsPickerRow(tr("aspect.ratio"), value: $draft.videoAspectRatio, options: VideoAspectRatio.allCases) { $0.rawValue }
                settingsDivider
                settingsPickerRow(tr("quality"), value: $draft.videoQuality, options: VideoQuality.allCases) { $0.rawValue }
                settingsDivider
                settingsPickerRow("FPS", value: $draft.videoFrameRate, options: VideoFrameRate.allCases) { $0.label }
                settingsDivider
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("compression.quality"))
                            .font(.headline)
                            .foregroundStyle(.white.opacity(0.92))
                        Text("\(Int(draft.videoCompressionQuality * 100))%")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.iconCyan)
                    }

                    Spacer()

                    Stepper("", value: $draft.videoCompressionQuality, in: 0.35...1.0, step: 0.05)
                        .labelsHidden()
                }
                .padding(16)
            }
            .background(darkCardFill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))

            Text(tr("video.help"))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.54))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var visualizerStyleSection: some View {
        VStack(alignment: .leading, spacing: sheetCardSpacing) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                    visualizerSettingsExpanded.toggle()
                }
            } label: {
                HStack {
                    sectionTitle(tr("visualizer.styles"), icon: "waveform.path")
                    Spacer()
                    Text(draft.visualizerStyle.displayName(language: language))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.58))
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.64))
                        .rotationEffect(.degrees(visualizerSettingsExpanded ? 0 : -90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if visualizerSettingsExpanded {
                LazyVGrid(columns: sheetTwoColumnGrid, spacing: sheetGridSpacing) {
                    ForEach(VisualizerStyle.allCases) { style in
                        Button {
                            draft.visualizerStyle = style
                        } label: {
                            VStack(alignment: .leading, spacing: 12) {
                                visualizerStyleSample(style)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 112)
                                    .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                                HStack(spacing: 8) {
                                    Text(style.displayName(language: language))
                                        .font(.headline.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.94))
                                        .lineLimit(1)
                                    Spacer()
                                    if draft.visualizerStyle == style {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.iconCyan)
                                    }
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(draft.visualizerStyle == style ? darkCardSelectedFill : darkCardFill)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .stroke(draft.visualizerStyle == style ? Color.iconPink.opacity(0.68) : .white.opacity(0.06), lineWidth: 1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))

                VStack(alignment: .leading, spacing: cardSpacing) {
                    Text(tr("visualizer.colors"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white.opacity(0.92))

                    LazyVGrid(columns: sheetTwoColumnGrid, spacing: sheetGridSpacing) {
                        ForEach(VisualizerColorPalette.allCases) { palette in
                            Button {
                                draft.visualizerPalette = palette
                            } label: {
                                HStack(spacing: 10) {
                                    paletteSwatch(palette)
                                    Text(palette.displayName(language: language))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.90))
                                        .lineLimit(1)
                                    Spacer()
                                    if draft.visualizerPalette == palette {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.iconCyan)
                                    }
                                }
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(draft.visualizerPalette == palette ? darkCardSelectedFill : darkCardFill)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .stroke(draft.visualizerPalette == palette ? Color.iconPink.opacity(0.62) : .white.opacity(0.06), lineWidth: 1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func paletteSwatch(_ palette: VisualizerColorPalette) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(palette.swiftUIColors.prefix(4).enumerated()), id: \.offset) { _, color in
                Rectangle()
                    .fill(color)
            }
        }
        .frame(width: 46, height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        }
    }

    private func visualizerStyleSample(_ style: VisualizerStyle) -> some View {
        TimelineView(.animation) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate
            visualizerStyleSampleContent(style, phase: phase)
                .padding(8)
        }
    }

    @ViewBuilder
    private func visualizerStyleSampleContent(_ style: VisualizerStyle, phase: TimeInterval) -> some View {
        ZStack {
            switch style {
            case .circularBars:
                sampleCircularBars(phase: phase)
            case .horizontalBars:
                sampleHorizontalBars(phase: phase)
            case .linearStroke:
                sampleLinearStroke(phase: phase)
            case .concentricRings:
                sampleConcentricRings(phase: phase)
            case .blob:
                sampleBlob(phase: phase)
            case .mirrorBars:
                sampleMirrorBars(phase: phase)
            case .neonTunnel:
                sampleNeonTunnel(phase: phase)
            case .particleOrbit:
                sampleParticleOrbit(phase: phase)
            case .spectrumGrid:
                sampleSpectrumGrid(phase: phase)
            case .ribbonWave:
                sampleRibbonWave(phase: phase)
            }
        }
    }

    private func sampleCircularBars(phase: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<28, id: \.self) { index in
                let pulse = 0.35 + 0.65 * abs(sin(phase * 3.5 + Double(index) * 0.47))
                Capsule()
                    .fill(waveformColors[index % waveformColors.count])
                    .frame(width: 4, height: CGFloat(18 + pulse * 34))
                    .offset(y: -34)
                    .rotationEffect(.degrees(Double(index) * 360 / 28))
            }
            Circle()
                .fill(.white.opacity(0.88))
                .frame(width: 34, height: 34)
        }
    }

    private func sampleHorizontalBars(phase: TimeInterval) -> some View {
        HStack(alignment: .center, spacing: 4) {
            ForEach(0..<24, id: \.self) { index in
                let pulse = 0.2 + 0.8 * abs(sin(phase * 4 + Double(index) * 0.38))
                Capsule()
                    .fill(waveformColors[index % waveformColors.count])
                    .frame(width: 4, height: CGFloat(8 + pulse * 62))
            }
        }
    }

    private func sampleLinearStroke(phase: TimeInterval) -> some View {
        Canvas { context, size in
            var path = Path()
            for index in 0..<36 {
                let x = size.width * CGFloat(index) / 35
                let y = size.height * (0.5 - CGFloat(sin(phase * 3 + Double(index) * 0.42)) * 0.27)
                if index == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            let stroke = StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
            context.stroke(path, with: .color(waveformColors.first ?? .iconCyan), style: stroke)
        }
        .padding(18)
    }

    private func sampleConcentricRings(phase: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<5, id: \.self) { index in
                Circle()
                    .stroke(waveformColors[index % waveformColors.count].opacity(0.82), lineWidth: CGFloat(2 + index))
                    .frame(width: CGFloat(28 + index * 18), height: CGFloat(28 + index * 18))
                    .scaleEffect(1 + CGFloat(abs(sin(phase * 2.5 + Double(index)))) * 0.04)
            }
        }
    }

    private func sampleBlob(phase: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<4, id: \.self) { index in
                Circle()
                    .fill(waveformColors[index % waveformColors.count].opacity(0.28))
                    .frame(width: CGFloat(46 + index * 18), height: CGFloat(38 + index * 14))
                    .scaleEffect(x: 1 + CGFloat(abs(sin(phase * 2 + Double(index)))) * 0.12, y: 1 - CGFloat(abs(cos(phase * 2 + Double(index)))) * 0.08)
                    .rotationEffect(.degrees(Double(index) * 35 + phase * 8))
                    .blur(radius: 3)
            }
            Circle()
                .fill(.white.opacity(0.9))
                .frame(width: 34, height: 34)
        }
    }

    private func sampleMirrorBars(phase: TimeInterval) -> some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<28, id: \.self) { index in
                let distance = abs(index - 14)
                let pulse = 0.25 + 0.75 * abs(sin(phase * 4 + Double(distance) * 0.44))
                Capsule()
                    .fill(waveformColors[index % waveformColors.count])
                    .frame(width: 4, height: CGFloat(10 + pulse * Double(58 - distance)))
            }
        }
    }

    private func sampleNeonTunnel(phase: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<7, id: \.self) { index in
                Circle()
                    .stroke(waveformColors[index % waveformColors.count].opacity(0.34 + Double(index) * 0.07), lineWidth: CGFloat(2 + index / 2))
                    .frame(width: CGFloat(34 + index * 14), height: CGFloat(34 + index * 14))
                    .rotationEffect(.degrees(Double(index) * 8 + phase * 8))
            }
        }
    }

    private func sampleParticleOrbit(phase: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<34, id: \.self) { index in
                let pulse = 0.35 + 0.65 * abs(sin(phase * 3.4 + Double(index) * 0.33))
                let angle = Double(index) * .pi * 2 / 34 + phase * 0.7
                Circle()
                    .fill(waveformColors[index % waveformColors.count])
                    .frame(width: CGFloat(4 + pulse * 8), height: CGFloat(4 + pulse * 8))
                    .offset(x: CGFloat(cos(angle)) * CGFloat(34 + pulse * 22), y: CGFloat(sin(angle)) * CGFloat(34 + pulse * 22))
            }
            Circle()
                .fill(.white.opacity(0.88))
                .frame(width: 28, height: 28)
        }
    }

    private func sampleSpectrumGrid(phase: TimeInterval) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(8), spacing: 5), count: 9), spacing: 5) {
            ForEach(0..<45, id: \.self) { index in
                let pulse = 0.25 + 0.75 * abs(sin(phase * 4.4 + Double(index) * 0.22))
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(waveformColors[index % waveformColors.count].opacity(0.20 + pulse * 0.72))
                    .frame(width: 8, height: 8)
                    .scaleEffect(0.72 + CGFloat(pulse) * 0.55)
            }
        }
    }

    private func sampleRibbonWave(phase: TimeInterval) -> some View {
        let colors = waveformColors

        return Canvas { context, size in
            drawRibbonSample(context: &context, size: size, phase: phase, colors: colors)
        }
        .padding(16)
    }

    private func drawRibbonSample(
        context: inout GraphicsContext,
        size: CGSize,
        phase: TimeInterval,
        colors: [Color]
    ) {
        for layer in 0..<4 {
            var path = Path()
            for index in 0..<42 {
                let x = size.width * CGFloat(index) / 41
                let wave = sin(phase * (2.5 + Double(layer) * 0.3) + Double(index) * 0.26)
                let y = size.height * (0.5 + CGFloat(layer - 2) * 0.09) - CGFloat(wave) * size.height * 0.18
                if index == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            let stroke = StrokeStyle(lineWidth: CGFloat(3 + layer), lineCap: .round, lineJoin: .round)
            context.stroke(path, with: .color(colors[layer % colors.count]), style: stroke)
        }
    }

    private func settingsPickerRow<T: Hashable & Identifiable>(
        _ title: String,
        value: Binding<T>,
        options: [T],
        label: @escaping (T) -> String
    ) -> some View {
        HStack {
            Text(title)
                .font(.headline)
                .foregroundStyle(.white.opacity(0.92))
            Spacer()
            Picker(title, selection: value) {
                ForEach(options) { option in
                    Text(label(option)).tag(option)
                }
            }
            .tint(.white.opacity(0.7))
        }
        .padding(16)
    }

    private var settingsDivider: some View {
        Rectangle()
            .fill(darkHairline)
            .frame(height: 1)
            .padding(.leading, 16)
    }

    private func actionButton(_ title: String, icon: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(prominent ? primaryBrandGradient : LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.08)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .foregroundStyle(.white.opacity(0.92))
        }
        .buttonStyle(.plain)
    }

    private func sectionTitle(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.title3.weight(.bold))
            .foregroundStyle(.white.opacity(0.92))
    }

    private func importSheetPhoto(_ item: PhotosPickerItem) {
        beginImportFeedback()
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw PhotoImportError.emptyPhotoData
                }

                let contentType = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
                let fileExtension = contentType.preferredFilenameExtension ?? "jpg"
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("sheet-photo-\(UUID().uuidString)")
                    .appendingPathExtension(fileExtension)

                try data.write(to: url, options: [.atomic])
                draft.inputType = .sheet
                try? await Task.sleep(for: .milliseconds(120))
                try audioEngine.importFile(from: url, into: &draft)
                historyStore.addImportedDraft(draft)
                selectedSheetPhoto = nil
            } catch {
                audioEngine.stopPreview()
                selectedSheetPhoto = nil
            }
            isImportingFile = false
        }
    }

    private func importVideoAudioPhoto(_ item: PhotosPickerItem) {
        beginImportFeedback()
        Task {
            do {
                guard let pickedVideo = try await item.loadTransferable(type: PickedVideo.self) else {
                    throw PhotoImportError.emptyPhotoData
                }

                try? await Task.sleep(for: .milliseconds(120))
                let audioURL = try await extractAudioOnly(from: pickedVideo.url)
                try audioEngine.importFile(from: audioURL, into: &draft)
                historyStore.addImportedDraft(draft)
                selectedVideoAudioPhoto = nil
            } catch {
                audioEngine.stopPreview()
                selectedVideoAudioPhoto = nil
            }
            isImportingFile = false
        }
    }

    private func loadingActionButton(
        title: String,
        loadingTitle: String,
        icon: String,
        prominent: Bool,
        isLoading: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                } else {
                    Image(systemName: icon)
                }

                Text(isLoading ? loadingTitle : title)
            }
            .font(.headline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(prominent ? primaryBrandGradient : LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.08)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .foregroundStyle(.white.opacity(isLoading ? 0.82 : 0.92))
        }
        .buttonStyle(.plain)
    }

    private func exportLoadingCard(title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(.white)
                .controlSize(.regular)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.94))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(mutedText)
                    .lineLimit(2)
            }

            Spacer()
        }
        .padding(14)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.iconCyan.opacity(0.18), lineWidth: 1)
        }
    }

    private func importVisualPhoto(_ item: PhotosPickerItem, kind: VisualPhotoKind) {
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw PhotoImportError.emptyPhotoData
                }

                let contentType = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
                let fileExtension = contentType.preferredFilenameExtension ?? "jpg"
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(kind.rawValue)-\(UUID().uuidString)")
                    .appendingPathExtension(fileExtension)

                try data.write(to: url, options: [.atomic])
                switch kind {
                case .background:
                    draft.backgroundImageURL = url
                    draft.backgroundMedia = [VisualBackgroundMedia(url: url, kind: .image)]
                    selectedBackgroundMedia = []
                case .avatar:
                    draft.avatarImageURL = url
                    selectedAvatarPhoto = nil
                }
            } catch {
                audioEngine.stopPreview()
                selectedBackgroundMedia = []
                selectedAvatarPhoto = nil
            }
        }
    }

    private func importBackgroundMedia(_ items: [PhotosPickerItem]) {
        Task {
            do {
                var media: [VisualBackgroundMedia] = []

                for item in items {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        continue
                    }

                    let contentType = item.supportedContentTypes.first { $0.conforms(to: .movie) || $0.conforms(to: .image) } ?? .jpeg
                    let isVideo = contentType.conforms(to: .movie)
                    let fileExtension = contentType.preferredFilenameExtension ?? (isVideo ? "mov" : "jpg")
                    let url = FileManager.default.temporaryDirectory
                        .appendingPathComponent("background-\(UUID().uuidString)")
                        .appendingPathExtension(fileExtension)

                    try data.write(to: url, options: [.atomic])
                    media.append(VisualBackgroundMedia(url: url, kind: isVideo ? .video : .image))
                }

                guard !media.isEmpty else {
                    throw PhotoImportError.emptyPhotoData
                }

                draft.backgroundMedia = media
                draft.backgroundImageURL = media.first(where: { $0.kind == .image })?.url
                selectedBackgroundMedia = []
            } catch {
                audioEngine.stopPreview()
                selectedBackgroundMedia = []
            }
        }
    }

    private var waveformProgress: CGFloat {
        let base = (draft.trimDuration - 15) / 15
        let sensitivityBoost: CGFloat
        switch draft.wavePreset?.sensitivity.lowercased() {
        case "high":
            sensitivityBoost = 0.22
        case "low":
            sensitivityBoost = -0.08
        default:
            sensitivityBoost = 0.08
        }
        let bassBoost = CGFloat((draft.wavePreset?.bassScale ?? 1) - 1) * 0.25
        return min(max(CGFloat(base) + sensitivityBoost + bassBoost, 0.15), 1)
    }

    private var waveformColors: [Color] {
        draft.visualizerPalette.swiftUIColors
    }

    private var supportedTypes: [UTType] {
        [.audio, .movie, .midi, .pdf, .image, .json, .smvPreset]
    }

    private func handleImportedFile(_ url: URL) {
        beginImportFeedback()
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            do {
                if url.pathExtension.lowercased() == "smv" {
                    let preset = try SMVWavePreset.load(from: url)
                    await MainActor.run {
                        draft.wavePreset = preset
                        draft.visualizerStyle = preset.suggestedStyle
                        isImportingFile = false
                    }
                    return
                }

                let importURL = isVideoSource(url) ? try await extractAudioOnly(from: url) : url
                try await MainActor.run {
                    try audioEngine.importFile(from: importURL, into: &draft)
                    historyStore.addImportedDraft(draft)
                }
            } catch {
                await MainActor.run {
                    audioEngine.stopPreview()
                }
            }
            await MainActor.run {
                isImportingFile = false
            }
        }
    }

    private func isVideoSource(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else {
            return false
        }
        return type.conforms(to: .movie)
    }

    private func extractAudioOnly(from videoURL: URL) async throws -> URL {
        let didStartAccess = videoURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                videoURL.stopAccessingSecurityScopedResource()
            }
        }

        let asset = AVURLAsset(url: videoURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else {
            throw PhotoImportError.videoHasNoAudio
        }

        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw PhotoImportError.videoAudioExportFailed
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("photo-video-audio-\(UUID().uuidString)")
            .appendingPathExtension("m4a")

        try? FileManager.default.removeItem(at: outputURL)
        exportSession.shouldOptimizeForNetworkUse = false
        try await exportSession.export(to: outputURL, as: .m4a)

        return outputURL
    }

    private func beginImportFeedback() {
        audioEngine.stopPreview()
        trimWaveformLevels = []
        isLoadingTrimWaveform = false
        isImportingFile = true
    }

    private func restoreHistoryItem(_ item: RingtoneHistoryItem) {
        guard let restoredDraft = historyStore.draft(from: item) else { return }

        audioEngine.stopPreview()
        trimWaveformLevels = []
        isLoadingTrimWaveform = false
        draft = restoredDraft
        showingHistory = false
    }

    private var backgroundPreviewIdentity: String {
        let mediaIdentity = draft.backgroundMedia
            .map { "\($0.kind.rawValue):\($0.url.path)" }
            .joined(separator: "|")
        return [mediaIdentity, draft.backgroundImageURL?.path ?? ""].joined(separator: "#")
    }

    private var trimWaveformIdentity: String {
        guard showingTrimEditor, !draft.useFullDuration else {
            return "trim-waveform-idle"
        }

        return [
            draft.importedFileURL?.path ?? "",
            draft.inputType.rawValue,
            draft.style.rawValue,
            draft.remixMode.rawValue,
            String(Int((draft.sanitizedImportedDuration ?? 0).rounded()))
        ].joined(separator: "#")
    }

    private func refreshTrimWaveform() async {
        guard showingTrimEditor, !draft.useFullDuration, draft.importedFileURL != nil else {
            trimWaveformLevels = []
            isLoadingTrimWaveform = false
            return
        }

        isLoadingTrimWaveform = true
        await Task.yield()
        let levels = await audioEngine.trimWaveformLevels(for: draft)
        guard !Task.isCancelled else { return }
        trimWaveformLevels = levels
        isLoadingTrimWaveform = false
    }

    private func loadBackgroundPreviewImage() async -> UIImage? {
        if let media = draft.backgroundMedia.first {
            switch media.kind {
            case .image:
                return UIImage(contentsOfFile: media.url.path)
            case .video:
                return await loadVideoThumbnail(from: media.url, maximumSize: CGSize(width: 900, height: 900))
            }
        }

        if let url = draft.backgroundImageURL {
            return UIImage(contentsOfFile: url.path)
        }

        return nil
    }
}

private enum PhotoImportError: LocalizedError {
    case emptyPhotoData
    case videoHasNoAudio
    case videoAudioExportFailed

    var errorDescription: String? {
        let language = AppLanguage.resolve(UserDefaults.standard.string(forKey: "appLanguageCode") ?? AppLanguage.vietnamese.rawValue)
        switch self {
        case .emptyPhotoData:
            return language.text("error.photoData")
        case .videoHasNoAudio:
            return language.text("error.videoHasNoAudio")
        case .videoAudioExportFailed:
            return language.text("error.videoAudioExportFailed")
        }
    }
}

private struct IntroTrimTimeline: View {
    @Binding var trimStart: Double
    @Binding var trimDuration: Double

    let totalDuration: Double
    let waveformLevels: [Double]
    let isWaveformLoading: Bool
    let playbackProgress: Double
    let playbackElapsed: Double
    let playbackTimelinePosition: Double
    let playbackRangeStart: Double
    let playbackRangeDuration: Double
    let isPlayingSelection: Bool
    let rangeText: String
    let selectedText: String
    let waveformText: String
    let helpText: String
    let onChange: () -> Void

    @State private var activeHandle: TimelineHandle?

    private enum TimelineHandle {
        case start
        case end
    }

    private var minimumSelection: Double {
        min(0.5, max(totalDuration, 0.1))
    }

    private var maximumSelection: Double {
        max(totalDuration, minimumSelection)
    }

    private var trimEnd: Double {
        min(trimStart + trimDuration, totalDuration)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(selectedText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))
                Spacer()
                Text(rangeText)
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(Color.iconCyan)
            }

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let songWidth = width
                let selectedStartX = xPosition(for: trimStart, width: songWidth)
                let selectedEndX = xPosition(for: trimEnd, width: songWidth)
                let selectedWidth = max(selectedEndX - selectedStartX, 8)
                let playheadX = xPosition(for: playbackTimelinePosition, width: songWidth)
                let playbackStartX = xPosition(for: playbackRangeStart, width: songWidth)
                let playbackEndX = xPosition(for: playbackRangeStart + playbackRangeDuration, width: songWidth)
                let playbackWidth = max(playbackEndX - playbackStartX, 8)

                ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.white.opacity(0.12))
                            .overlay(alignment: .topLeading) {
                                TimelineTicks()
                                    .stroke(.white.opacity(0.15), lineWidth: 1)
                            }
                            .overlay {
                                TimelineWaveformView(levels: waveformLevels, isLoading: isWaveformLoading)
                                    .clipShape(Capsule())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 6)
	                            }

                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [.iconPink.opacity(0.34), .iconCyan.opacity(0.24)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .overlay {
                                Capsule()
                                    .stroke(Color.iconPink.opacity(0.82), lineWidth: 1.4)
                            }
                            .frame(width: selectedWidth)
                            .offset(x: selectedStartX)
                            .shadow(color: Color.iconPink.opacity(0.24), radius: 10, y: 3)

                        if isPlayingSelection {
                            Capsule()
                                .fill(Color.iconCyan.opacity(0.11))
                                .overlay {
                                    Capsule()
                                        .stroke(Color.iconCyan.opacity(0.92), lineWidth: 1.8)
                                }
                                .frame(width: playbackWidth)
                                .offset(x: playbackStartX)
                                .shadow(color: Color.iconCyan.opacity(0.22), radius: 8, y: 2)
                        }

                        handleView
                            .offset(x: selectedStartX - 11)

                        handleView
                            .offset(x: selectedEndX - 11)

                        if isPlayingSelection {
                            playheadView
                                .offset(x: min(max(playheadX - 1.5, 0), songWidth - 3))
                                .transition(.opacity)

                            Text(formatTime(playbackTimelinePosition))
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.58), in: Capsule())
                                .offset(x: min(max(playheadX - 22, 0), max(songWidth - 46, 0)), y: -43)
                        }

                        if !waveformLevels.isEmpty || isWaveformLoading {
                            Text(isWaveformLoading ? "\(waveformText)..." : waveformText)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.58))
                                .offset(x: max(songWidth - 86, 8), y: 24)
                        }

                        Text(selectedText)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: selectedWidth)
                            .offset(x: selectedStartX, y: -24)

                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        let x = min(max(value.location.x, 0), songWidth)
                                        if activeHandle == nil {
                                            activeHandle = abs(x - selectedStartX) <= abs(x - selectedEndX) ? .start : .end
                                        }
                                        updateSelection(handle: activeHandle ?? .end, x: x, width: songWidth)
                                    }
                                    .onEnded { _ in
                                        activeHandle = nil
                                        onChange()
                                    }
                            )
                }
                .frame(width: songWidth)
            }
            .frame(height: 82)

            HStack {
                Text(formatTime(trimStart))
                Spacer()
                Text(formatTime(trimEnd))
            }
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(.white.opacity(0.62))

            Text(helpText)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.52))
        }
        .padding(14)
        .background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var handleView: some View {
        Circle()
            .fill(.white)
            .frame(width: 22, height: 22)
            .overlay {
                Circle()
                    .stroke(Color.iconPink.opacity(0.9), lineWidth: 3)
            }
            .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
    }

    private var playheadView: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(.white)
            .frame(width: 3, height: 58)
            .shadow(color: .white.opacity(0.45), radius: 8)
            .overlay(alignment: .top) {
                Circle()
                    .fill(.white)
                    .frame(width: 9, height: 9)
                    .offset(y: -4)
            }
    }

    private func xPosition(for seconds: Double, width: CGFloat) -> CGFloat {
        guard totalDuration > 0 else { return 0 }
        return CGFloat(min(max(seconds / totalDuration, 0), 1)) * width
    }

    private func seconds(for x: CGFloat, width: CGFloat) -> Double {
        guard width > 0, totalDuration > 0 else { return 0 }
        return (Double(x / width) * totalDuration).rounded()
    }

    private func updateSelection(handle: TimelineHandle, x: CGFloat, width: CGFloat) {
        let value = seconds(for: x, width: width)

        switch handle {
        case .start:
            let currentEnd = trimEnd
            let minStart = max(0, currentEnd - maximumSelection)
            let maxStart = max(0, currentEnd - minimumSelection)
            trimStart = min(max(value, minStart), maxStart)
            trimDuration = min(max(currentEnd - trimStart, minimumSelection), maximumSelection)
        case .end:
            let minEnd = min(totalDuration, trimStart + minimumSelection)
            let maxEnd = min(totalDuration, trimStart + maximumSelection)
            let newEnd = min(max(value, minEnd), maxEnd)
            trimDuration = min(max(newEnd - trimStart, minimumSelection), maximumSelection)
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let rounded = max(Int(seconds.rounded()), 0)
        let minutes = rounded / 60
        let secondsPart = rounded % 60
        return String(format: "%d:%02d", minutes, secondsPart)
    }
}

private struct TimelineTicks: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let ticks = 12
        for index in 0...ticks {
            let x = rect.minX + rect.width * CGFloat(index) / CGFloat(ticks)
            path.move(to: CGPoint(x: x, y: rect.midY - 7))
            path.addLine(to: CGPoint(x: x, y: rect.midY + 7))
        }
        return path
    }
}

private struct TimelineWaveformView: View {
    let levels: [Double]
    let isLoading: Bool

    private var displayLevels: [Double] {
        if !levels.isEmpty {
            return levels
        }

        return (0..<52).map { index in
            0.18 + 0.34 * abs(sin(Double(index) * 0.32))
        }
    }

    var body: some View {
        Canvas { context, size in
            let values = displayLevels
            guard !values.isEmpty, size.width > 0, size.height > 0 else { return }

            let step = size.width / CGFloat(values.count)
            let centerY = size.height / 2
            for (index, value) in values.enumerated() {
                let normalized = CGFloat(min(max(value, 0.05), 1))
                let barHeight = max(size.height * 0.18, size.height * normalized)
                let barWidth = max(1.6, step * 0.58)
                let x = CGFloat(index) * step + (step - barWidth) / 2
                let rect = CGRect(
                    x: x,
                    y: centerY - barHeight / 2,
                    width: barWidth,
                    height: barHeight
                )
                let alpha = isLoading ? 0.18 : 0.34 + Double(normalized) * 0.48
                context.fill(
                    Path(roundedRect: rect, cornerRadius: barWidth / 2),
                    with: .color(.white.opacity(alpha))
                )
            }
        }
        .opacity(isLoading || !levels.isEmpty ? 1 : 0)
        .animation(.easeInOut(duration: 0.2), value: isLoading)
        .animation(.easeInOut(duration: 0.2), value: levels.count)
    }
}

private func loadVideoThumbnail(from url: URL, maximumSize: CGSize? = nil) async -> UIImage? {
    let asset = AVURLAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    if let maximumSize {
        generator.maximumSize = maximumSize
    }

    guard let cgImage = try? await generator.image(at: .zero).image else {
        return nil
    }
    return UIImage(cgImage: cgImage)
}

private enum VisualPhotoKind: String {
    case background
    case avatar
}

private struct PickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let fileExtension = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copiedURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("picked-video-\(UUID().uuidString)")
                .appendingPathExtension(fileExtension)

            try? FileManager.default.removeItem(at: copiedURL)
            try FileManager.default.copyItem(at: received.file, to: copiedURL)
            return PickedVideo(url: copiedURL)
        }
    }
}

private struct WaveReviewView: View {
    let draft: RingtoneDraft
    let waveformColors: [Color]

    @Environment(\.dismiss) private var dismiss
    @State private var isAnimating = true
    @State private var reviewBackgroundImage: UIImage?
    @AppStorage("appLanguageCode") private var appLanguageCode = AppLanguage.vietnamese.rawValue

    private var language: AppLanguage {
        AppLanguage.resolve(appLanguageCode)
    }

    private func tr(_ key: String) -> String {
        language.text(key)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        .iconMidnight,
                        .iconDeepViolet,
                        .iconBlack
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                VStack(spacing: 22) {
                    reviewCanvas

                    VStack(spacing: 10) {
                        Text(draft.wavePreset?.summary ?? tr("default.wave"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.72))
                            .multilineTextAlignment(.center)

                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                isAnimating.toggle()
                            }
                        } label: {
                            Label(isAnimating ? tr("pause.review") : tr("play.review.short"), systemImage: isAnimating ? "pause.fill" : "play.fill")
                                .font(.headline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(
                                    LinearGradient(
                                        colors: [.iconViolet, .iconPink, .iconCoral],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ),
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                                )
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.vertical, 20)
            }
            .navigationTitle(tr("wave.review"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(tr("close")) {
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            reviewBackgroundImage = await Self.loadReviewBackgroundImage(from: draft)
        }
    }

    private static func loadReviewBackgroundImage(from draft: RingtoneDraft) async -> UIImage? {
        if let media = draft.backgroundMedia.first {
            switch media.kind {
            case .image:
                return UIImage(contentsOfFile: media.url.path)
            case .video:
                return await loadVideoThumbnail(from: media.url)
            }
        }

        return draft.backgroundImageURL.flatMap { UIImage(contentsOfFile: $0.path) }
    }

    private var reviewCanvas: some View {
        GeometryReader { proxy in
            let canvasSize = reviewSize(in: proxy.size)

            ZStack {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(.black.opacity(0.38))
                    .frame(width: canvasSize.width, height: canvasSize.height)
                    .overlay {
                        if let image = reviewBackgroundImage {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .opacity(0.30)
                                .frame(width: canvasSize.width, height: canvasSize.height)
                                .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                        }
                    }
                    .overlay {
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.68)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 34, style: .continuous)
                            .stroke(.white.opacity(0.09), lineWidth: 1)
                    }

                TimelineView(.animation) { timeline in
                    let phase = isAnimating ? timeline.date.timeIntervalSinceReferenceDate : 0
                    VStack(spacing: 28) {
                        Spacer()
                        if draft.wavePreset?.shapeType.lowercased() == "circle" {
                            reviewCircularWave(phase: phase)
                        } else {
                            reviewLinearWave(phase: phase)
                        }
                        Spacer()
                        reviewCaption
                    }
                    .padding(24)
                    .frame(width: canvasSize.width, height: canvasSize.height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 540)
    }

    private func reviewSize(in available: CGSize) -> CGSize {
        let ratio = draft.videoAspectRatio.pixelSize
        let aspect = CGFloat(ratio.width) / CGFloat(ratio.height)
        let maxWidth = available.width - 32
        let maxHeight = available.height

        if maxWidth / maxHeight > aspect {
            return CGSize(width: maxHeight * aspect, height: maxHeight)
        }
        return CGSize(width: maxWidth, height: maxWidth / aspect)
    }

    private func reviewCircularWave(phase: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<72, id: \.self) { index in
                let pulse = 0.55 + 0.45 * abs(sin(phase * 3.2 + Double(index) * 0.27))
                Capsule()
                    .fill(waveformColors[index % waveformColors.count])
                    .frame(width: 5, height: CGFloat(24 + pulse * 76))
                    .offset(y: -148)
                    .rotationEffect(.degrees(Double(index) * 360 / 72))
                    .opacity(0.92)
            }

            avatar
                .frame(width: 174, height: 174)
        }
        .frame(width: 330, height: 330)
    }

    private func reviewLinearWave(phase: TimeInterval) -> some View {
        VStack(spacing: 34) {
            avatar
                .frame(width: 154, height: 154)

            HStack(alignment: .center, spacing: 5) {
                ForEach(0..<54, id: \.self) { index in
                    let pulse = 0.25 + 0.75 * abs(sin(phase * 4.0 + Double(index) * 0.34))
                    Capsule()
                        .fill(waveformColors[index % waveformColors.count])
                        .frame(width: 4, height: CGFloat(16 + pulse * 118))
                }
            }
            .frame(height: 150)
        }
    }

    private var avatar: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.48))
                .shadow(color: .black.opacity(0.4), radius: 22, y: 12)

            if let url = draft.avatarImageURL, let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .clipShape(Circle())
                    .padding(6)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 58, weight: .bold))
                    .foregroundStyle(.white.opacity(0.94))
            }
        }
    }

    private var reviewCaption: some View {
        VStack(spacing: 6) {
            Text(draft.previewTitle(language: language))
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text("\(draft.videoAspectRatio.rawValue) • \(draft.videoQuality.rawValue) • \(draft.videoFrameRate.label) FPS")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.58))
        }
    }
}

private extension UTType {
    static let smvPreset = UTType(filenameExtension: "smv") ?? .data
}

private extension Color {
    static let iconBlack = Color(red: 0.025, green: 0.015, blue: 0.060)
    static let iconMidnight = Color(red: 0.060, green: 0.020, blue: 0.170)
    static let iconDeepViolet = Color(red: 0.170, green: 0.030, blue: 0.360)
    static let iconViolet = Color(red: 0.330, green: 0.050, blue: 0.900)
    static let iconPink = Color(red: 1.000, green: 0.030, blue: 0.500)
    static let iconCoral = Color(red: 1.000, green: 0.300, blue: 0.260)
    static let iconCyan = Color(red: 0.160, green: 0.900, blue: 1.000)
    static let iconCard = Color(red: 0.090, green: 0.060, blue: 0.140)
    static let iconSelectedCard = Color(red: 0.240, green: 0.070, blue: 0.300)

    nonisolated init?(hexString: String) {
        var value = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") {
            value.removeFirst()
        }

        guard value.count == 6, let number = Int(value, radix: 16) else {
            return nil
        }

        let red = Double((number >> 16) & 0xff) / 255
        let green = Double((number >> 8) & 0xff) / 255
        let blue = Double(number & 0xff) / 255
        self.init(red: red, green: green, blue: blue)
    }
}

private extension VisualizerColorPalette {
    var swiftUIColors: [Color] {
        switch self {
        case .iconNeon:
            return [.iconCyan, .iconPink, .iconViolet, .iconCoral]
        case .aurora:
            return [
                Color(red: 0.24, green: 1.00, blue: 0.74),
                Color(red: 0.16, green: 0.90, blue: 1.00),
                Color(red: 0.46, green: 0.42, blue: 1.00),
                Color(red: 0.93, green: 0.36, blue: 1.00)
            ]
        case .candy:
            return [
                Color(red: 1.00, green: 0.22, blue: 0.63),
                Color(red: 1.00, green: 0.62, blue: 0.36),
                Color(red: 1.00, green: 0.88, blue: 0.34),
                Color(red: 0.42, green: 0.86, blue: 1.00)
            ]
        case .ocean:
            return [
                Color(red: 0.10, green: 0.92, blue: 1.00),
                Color(red: 0.10, green: 0.56, blue: 1.00),
                Color(red: 0.08, green: 0.30, blue: 0.80),
                Color(red: 0.78, green: 0.96, blue: 1.00)
            ]
        case .sunset:
            return [
                Color(red: 1.00, green: 0.27, blue: 0.24),
                Color(red: 1.00, green: 0.52, blue: 0.23),
                Color(red: 1.00, green: 0.08, blue: 0.50),
                Color(red: 0.48, green: 0.12, blue: 0.95)
            ]
        case .monoGlow:
            return [
                .white,
                Color(red: 0.82, green: 0.88, blue: 1.00),
                Color(red: 0.54, green: 0.70, blue: 1.00),
                Color(red: 0.30, green: 0.42, blue: 0.72)
            ]
        }
    }
}

private extension VideoOverlayTint {
    var swiftUIGradient: LinearGradient {
        LinearGradient(
            colors: overlayColors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var swatchGradient: LinearGradient {
        LinearGradient(
            colors: swatchColors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var overlayColors: [Color] {
        switch self {
        case .none:
            return [.clear, .clear]
        case .softDark:
            return [Color.black.opacity(0.20), Color.black.opacity(0.62)]
        case .neonPink:
            return [Color.iconViolet.opacity(0.34), Color.iconPink.opacity(0.42)]
        case .cyanBlue:
            return [Color(red: 0.02, green: 0.20, blue: 0.42).opacity(0.34), Color.iconCyan.opacity(0.26)]
        case .sunset:
            return [Color.iconCoral.opacity(0.38), Color.iconPink.opacity(0.34)]
        case .deepViolet:
            return [Color.iconDeepViolet.opacity(0.42), Color.iconBlack.opacity(0.68)]
        }
    }

    private var swatchColors: [Color] {
        switch self {
        case .none:
            return [Color.white.opacity(0.18), Color.black.opacity(0.35)]
        case .softDark:
            return [.black.opacity(0.42), .black.opacity(0.88)]
        case .neonPink:
            return [.iconViolet, .iconPink]
        case .cyanBlue:
            return [Color(red: 0.06, green: 0.34, blue: 0.78), .iconCyan]
        case .sunset:
            return [.iconCoral, .iconPink]
        case .deepViolet:
            return [.iconDeepViolet, .iconBlack]
        }
    }
}

#Preview {
    ContentView()
}
