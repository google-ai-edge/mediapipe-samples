// Copyright 2026 The MediaPipe Authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import AVFoundation
import Foundation
import MediaPipeSampleUI
import Observation

/// Curated utterance preset for one-tap interactive exploration.
public struct TextToSpeechPreset: Identifiable, Equatable, Sendable {
  public let id: String
  public let label: String
  public let text: String

  public init(id: String, label: String, text: String) {
    self.id = id
    self.label = label
    self.text = text
  }

  public static let defaults: [TextToSpeechPreset] = [
    TextToSpeechPreset(
      id: "welcome",
      label: "Welcome",
      text: "Hello from MediaPipe Text to Speech, running entirely on device!"
    ),
    TextToSpeechPreset(
      id: "pangram",
      label: "Pangram",
      text: "The quick brown fox jumps over the lazy dog near the quiet river bank."
    ),
    TextToSpeechPreset(
      id: "numbers",
      label: "Numbers",
      text: "Your order of 3 items totals $42.50 and will arrive on Friday, March 14th, at 9 a.m."
    ),
    TextToSpeechPreset(
      id: "questions",
      label: "Questions",
      text: "Did you know this voice is synthesized right on your phone? No cloud required!"
    ),
    TextToSpeechPreset(
      id: "story",
      label: "Paragraph",
      text:
        "Text-to-speech converts written words into natural audio right on your device, so your text stays private and works even in airplane mode."
    ),
  ]

  /// Returns curated sample texts in the language matching `localeTag` (e.g. `en-US`, `fr-FR`, `ja`).
  public static func presets(for localeTag: String) -> [TextToSpeechPreset] {
    let normalized = localeTag
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "_", with: "-")
      .lowercased()
    let baseLanguage = normalized.split(separator: "-").first.map(String.init) ?? ""

    switch baseLanguage {
    case "en":
      if normalized == "en-gb" {
        return [
          TextToSpeechPreset(
            id: "welcome",
            label: "Welcome",
            text: "Hello from MediaPipe Text to Speech, running completely on your device!"
          ),
          TextToSpeechPreset(
            id: "pangram",
            label: "Pangram",
            text: "The quick brown fox jumps over the lazy dog near the quiet river bank."
          ),
          TextToSpeechPreset(
            id: "numbers",
            label: "Numbers",
            text: "Your order of 3 items comes to £42.50 and will arrive on Friday, 14 March, at 9 a.m."
          ),
          TextToSpeechPreset(
            id: "questions",
            label: "Questions",
            text: "Did you know this voice is generated right on your phone? No internet required!"
          ),
          TextToSpeechPreset(
            id: "story",
            label: "Paragraph",
            text:
              "Text-to-speech turns written words into natural audio directly on your device, keeping your text private even in aeroplane mode."
          ),
        ]
      }
      return defaults
    case "es":
      return [
        TextToSpeechPreset(
          id: "welcome",
          label: "Welcome",
          text: "¡Hola desde MediaPipe Text to Speech, ejecutándose completamente en tu dispositivo!"
        ),
        TextToSpeechPreset(
          id: "pangram",
          label: "Pangram",
          text: "El veloz zorro marrón salta sobre el perro perezoso junto a la tranquila orilla del río."
        ),
        TextToSpeechPreset(
          id: "numbers",
          label: "Numbers",
          text: "Tu pedido de 3 artículos suma 42,50 euros y llegará el viernes 14 de marzo a las 9 de la mañana."
        ),
        TextToSpeechPreset(
          id: "questions",
          label: "Questions",
          text: "¿Sabías que esta voz se sintetiza directamente en tu teléfono, sin conexión a la nube?"
        ),
        TextToSpeechPreset(
          id: "story",
          label: "Paragraph",
          text:
            "La síntesis de voz convierte palabras escritas en audio natural directamente en tu dispositivo, manteniendo tus textos privados incluso en modo avión."
        ),
      ]
    case "fr":
      return [
        TextToSpeechPreset(
          id: "welcome",
          label: "Welcome",
          text: "Bonjour depuis MediaPipe Text to Speech, exécuté entièrement sur votre appareil !"
        ),
        TextToSpeechPreset(
          id: "pangram",
          label: "Pangram",
          text: "Portez ce vieux whisky au juge blond qui fume près de la rivière tranquille."
        ),
        TextToSpeechPreset(
          id: "numbers",
          label: "Numbers",
          text: "Votre commande de 3 articles s'élève à 42,50 euros et arrivera vendredi 14 mars à 9 heures."
        ),
        TextToSpeechPreset(
          id: "questions",
          label: "Questions",
          text: "Saviez-vous que cette voix est synthétisée directement sur votre téléphone, sans nuage ?"
        ),
        TextToSpeechPreset(
          id: "story",
          label: "Paragraph",
          text:
            "La synthèse vocale transforme un texte écrit en audio naturel directement sur votre appareil, afin que vos données restent privées même en mode avion."
        ),
      ]
    case "de":
      return [
        TextToSpeechPreset(
          id: "welcome",
          label: "Welcome",
          text: "Hallo von MediaPipe Text to Speech, vollständig direkt auf deinem Gerät!"
        ),
        TextToSpeechPreset(
          id: "pangram",
          label: "Pangram",
          text: "Victor jagt zwölf Boxkämpfer quer über den großen Sylter Deich."
        ),
        TextToSpeechPreset(
          id: "numbers",
          label: "Numbers",
          text: "Deine Bestellung über 3 Artikel kostet 42,50 Euro und kommt am Freitag, den 14. März, um 9 Uhr an."
        ),
        TextToSpeechPreset(
          id: "questions",
          label: "Questions",
          text: "Wusstest du, dass diese Stimme direkt auf deinem Smartphone erzeugt wird? Ganz ohne Cloud!"
        ),
        TextToSpeechPreset(
          id: "story",
          label: "Paragraph",
          text:
            "Sprachsynthese verwandelt geschriebenen Text direkt auf deinem Gerät in natürliche Sprache und funktioniert sogar im Flugmodus."
        ),
      ]
    case "it":
      return [
        TextToSpeechPreset(
          id: "welcome",
          label: "Welcome",
          text: "Ciao da MediaPipe Text to Speech, eseguito interamente sul tuo dispositivo!"
        ),
        TextToSpeechPreset(
          id: "pangram",
          label: "Pangram",
          text: "La veloce volpe marrone salta sopra il cane pigro vicino alla riva tranquilla del fiume."
        ),
        TextToSpeechPreset(
          id: "numbers",
          label: "Numbers",
          text: "Il tuo ordine di 3 articoli ammonta a 42,50 euro e arriverà venerdì 14 marzo alle 9 del mattino."
        ),
        TextToSpeechPreset(
          id: "questions",
          label: "Questions",
          text: "Sapevi che questa voce viene sintetizzata direttamente sul tuo telefono, senza cloud?"
        ),
        TextToSpeechPreset(
          id: "story",
          label: "Paragraph",
          text:
            "La sintesi vocale trasforma le parole scritte in audio naturale direttamente sul tuo dispositivo, mantenendo i tuoi testi privati anche in modalità aereo."
        ),
      ]
    case "pt":
      return [
        TextToSpeechPreset(
          id: "welcome",
          label: "Welcome",
          text: "Olá do MediaPipe Text to Speech, rodando inteiramente no seu dispositivo!"
        ),
        TextToSpeechPreset(
          id: "pangram",
          label: "Pangram",
          text: "A rápida raposa marrom salta sobre o cachorro preguiçoso perto da margem tranquila do rio."
        ),
        TextToSpeechPreset(
          id: "numbers",
          label: "Numbers",
          text: "Seu pedido de 3 itens totaliza 42 reais e 50 centavos e chegará na sexta-feira, 14 de março, às 9 horas."
        ),
        TextToSpeechPreset(
          id: "questions",
          label: "Questions",
          text: "Você sabia que esta voz é sintetizada diretamente no seu celular, sem precisar da nuvem?"
        ),
        TextToSpeechPreset(
          id: "story",
          label: "Paragraph",
          text:
            "A conversão de texto em fala transforma palavras escritas em áudio natural no próprio dispositivo, mantendo tudo privado mesmo no modo avião."
        ),
      ]
    case "ja":
      return [
        TextToSpeechPreset(
          id: "welcome",
          label: "Welcome",
          text: "オンデバイスで動作するMediaPipeテキスト読み上げへようこそ。"
        ),
        TextToSpeechPreset(
          id: "pangram",
          label: "Pangram",
          text: "静かな川岸の近くで、素早い茶色のキツネがのんびりした犬を飛び越えます。"
        ),
        TextToSpeechPreset(
          id: "numbers",
          label: "Numbers",
          text: "ご注文の3点は合計4250円で、3月14日金曜日の午前9時にお届け予定です。"
        ),
        TextToSpeechPreset(
          id: "questions",
          label: "Questions",
          text: "この音声がクラウドを使わずにスマートフォン上で直接合成されていることをご存知でしたか？"
        ),
        TextToSpeechPreset(
          id: "story",
          label: "Paragraph",
          text:
            "テキスト読み上げは書かれた文章を端末上で自然な音声に変換するため、プライバシーを保ったまま機内モードでも利用できます。"
        ),
      ]
    case "zh":
      return [
        TextToSpeechPreset(
          id: "welcome",
          label: "Welcome",
          text: "欢迎使用完全在设备端运行的MediaPipe语音合成！"
        ),
        TextToSpeechPreset(
          id: "pangram",
          label: "Pangram",
          text: "敏捷的棕色狐狸在安静的河岸边跳过懒惰的小狗。"
        ),
        TextToSpeechPreset(
          id: "numbers",
          label: "Numbers",
          text: "您订购的3件商品总计42.5元，将于3月14日星期五上午9点送达。"
        ),
        TextToSpeechPreset(
          id: "questions",
          label: "Questions",
          text: "您知道这段语音是直接在手机上本地合成的，无需云端连接吗？"
        ),
        TextToSpeechPreset(
          id: "story",
          label: "Paragraph",
          text:
            "文本转语音可以直接在您的设备上将文字转换为自然的语音，即使在飞行模式下也能保护隐私并离线使用。"
        ),
      ]
    case "hi":
      return [
        TextToSpeechPreset(
          id: "welcome",
          label: "Welcome",
          text: "ऑन-डिवाइस चलने वाले मीडियापाइप टेक्स्ट टू स्पीच में आपका स्वागत है!"
        ),
        TextToSpeechPreset(
          id: "pangram",
          label: "Pangram",
          text: "शांत नदी के किनारे एक फुर्तीली भूरी लोमड़ी आलसी कुत्ते के ऊपर से कूद गई।"
        ),
        TextToSpeechPreset(
          id: "numbers",
          label: "Numbers",
          text: "आपके 3 आइटम का कुल मूल्य 425 रुपये है और यह शुक्रवार 14 मार्च को सुबह 9 बजे पहुंचेगा।"
        ),
        TextToSpeechPreset(
          id: "questions",
          label: "Questions",
          text: "क्या आप जानते हैं कि यह आवाज़ सीधे आपके फ़ोन पर बिना इंटरनेट के बनाई गई है?"
        ),
        TextToSpeechPreset(
          id: "story",
          label: "Paragraph",
          text:
            "टेक्स्ट-टू-स्पीच लिखे हुए शब्दों को सीधे आपके डिवाइस पर स्वाभाविक आवाज़ में बदलता है, जिससे आपका डेटा सुरक्षित रहता है।"
        ),
      ]
    case "ko":
      return [
        TextToSpeechPreset(
          id: "welcome",
          label: "Welcome",
          text: "기기에서 바로 실행되는 MediaPipe 음성 합성에 오신 것을 환영합니다!"
        ),
        TextToSpeechPreset(
          id: "pangram",
          label: "Pangram",
          text: "조용한 강가 근처에서 재빠른 갈색 여우가 게으른 개를 훌쩍 뛰어넘습니다."
        ),
        TextToSpeechPreset(
          id: "numbers",
          label: "Numbers",
          text: "주문하신 3개 상품의 합계는 42,500원이며 3월 14일 금요일 오전 9시에 도착합니다."
        ),
        TextToSpeechPreset(
          id: "questions",
          label: "Questions",
          text: "이 음성이 클라우드 없이 스마트폰에서 직접 생성된다는 사실을 알고 계셨나요?"
        ),
        TextToSpeechPreset(
          id: "story",
          label: "Paragraph",
          text:
            "음성 합성 기능은 작성된 문장을 기기에서 자연스러운 오디오로 변환하여 비행기 모드에서도 안전하게 사용할 수 있습니다."
        ),
      ]
    default:
      return defaults
    }
  }
}

/// Observable MainActor ViewModel driving the MediaPipe Text-to-Speech sample.
@Observable
@MainActor
public final class TextToSpeechViewModel {
  public static let minSpeakingRate: Float = 0.75
  public static let maxSpeakingRate: Float = 1.40

  public var textToSynthesize: String {
    didSet {
      if oldValue != textToSynthesize {
        errorMessage = nil
      }
    }
  }

  public private(set) var selectedModel: TextToSpeechModelOption
  public private(set) var selectedDelegate: TextToSpeechDelegateOption
  public private(set) var speakingRate: Float

  public private(set) var availableVoices: [TextToSpeechVoice] = []
  public private(set) var availableLanguages: [String] = []
  public private(set) var selectedLanguage: String = ""
  public private(set) var selectedVoiceId: String = ""

  public private(set) var isModelLoading: Bool = false
  public private(set) var isSynthesizing: Bool = false
  public private(set) var isStreaming: Bool = false
  public private(set) var isPlaying: Bool = false
  public private(set) var playbackProgress: Double = 0.0
  public private(set) var streamedChunkCount: Int = 0
  public private(set) var streamedTtfaMs: Double?
  public private(set) var isReady: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var result: TextToSpeechSynthesisResult?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  private let helper: TextToSpeechHelper
  private let audioPlayer = AudioPlaybackController()
  private let autoSynthesizeOnInitialLoad: Bool
  private let playAudioOnInitialAutoSynthesize: Bool
  private var hasCompletedInitialSynthesis: Bool = false
  private var activeTask: Task<Void, Never>?
  private var playbackProgressTask: Task<Void, Never>?
  private var generation: UInt64 = 0

  public var isBusy: Bool {
    isModelLoading || isSynthesizing
  }

  public var canSynthesize: Bool {
    !isBusy
      && isReady
      && !textToSynthesize.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  public var canReplay: Bool {
    !isBusy && !isPlaying && (result?.samples.isEmpty == false)
  }

  public var filteredVoices: [TextToSpeechVoice] {
    guard !selectedLanguage.isEmpty else { return availableVoices }
    let matching = availableVoices.filter { $0.locale == selectedLanguage }
    return matching.isEmpty ? availableVoices : matching
  }

  public var selectedVoice: TextToSpeechVoice? {
    availableVoices.first { $0.voiceId == selectedVoiceId } ?? filteredVoices.first
  }

  public var availableUiDelegates: [TextToSpeechDelegateOption] {
    selectedModel.supportedUiDelegates
  }

  public var activePresets: [TextToSpeechPreset] {
    TextToSpeechPreset.presets(for: selectedLanguage)
  }

  public var activePresetID: String? {
    activePresets.first { $0.text == textToSynthesize }?.id
      ?? TextToSpeechPreset.defaults.first { $0.text == textToSynthesize }?.id
  }

  public var headerSubtitle: String {
    var parts = [selectedModel.displayName]
    if let voice = selectedVoice {
      parts.append(voice.shortLabel)
    }
    parts.append(selectedDelegate.shortName)
    return parts.joined(separator: " · ")
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading \(selectedModel.displayName)…")
    }
    if isSynthesizing {
      if isStreaming && streamedChunkCount > 0 {
        if let ttfa = streamedTtfaMs {
          return .loading(
            String(format: "Streaming #%d (%.0f ms)…", streamedChunkCount, ttfa)
          )
        }
        return .loading("Streaming chunk #\(streamedChunkCount)…")
      }
      return .loading(isStreaming ? "Streaming speech…" : "Synthesizing speech…")
    }
    if isPlaying {
      return .ready("Playing Audio")
    }
    if errorMessage != nil && !isReady {
      return .failed("Model unavailable")
    }
    if isReady {
      return .ready("Ready · On-Device")
    }
    return .loading("Initializing…")
  }

  public init(
    model: TextToSpeechModelOption = .kokoro82mCpu,
    delegate: TextToSpeechDelegateOption = .cpu,
    speakingRate: Float = 1.0,
    locator: SampleModelLocator = SampleModelLocator(),
    autoLoad: Bool = true,
    autoSynthesizeOnInitialLoad: Bool = false,
    playAudioOnInitialAutoSynthesize: Bool = false
  ) {
    self.textToSynthesize = TextToSpeechPreset.defaults[0].text
    self.selectedModel = model
    self.selectedDelegate = delegate
    self.speakingRate = Self.clampSpeakingRate(speakingRate)
    self.helper = TextToSpeechHelper(locator: locator)
    self.autoSynthesizeOnInitialLoad = autoSynthesizeOnInitialLoad
    self.playAudioOnInitialAutoSynthesize = playAudioOnInitialAutoSynthesize

    if autoLoad {
      scheduleReload()
    }
  }

  // MARK: - Synchronous UI Actions

  public func applyPreset(_ preset: TextToSpeechPreset) {
    textToSynthesize = preset.text
    errorMessage = nil
  }

  public func selectLanguage(_ locale: String) {
    guard selectedLanguage != locale else { return }
    let previousLocale = selectedLanguage
    selectedLanguage = locale
    let voices = filteredVoices
    if !voices.contains(where: { $0.voiceId == selectedVoiceId }) {
      selectedVoiceId =
        voices.first(where: { $0.voiceId == "af_heart" })?.voiceId
        ?? voices.first?.voiceId
        ?? ""
    }
    updateSampleTextForLanguageChange(from: previousLocale, to: locale)
  }

  public func selectVoice(_ voiceId: String) {
    guard let voice = availableVoices.first(where: { $0.voiceId == voiceId }) else { return }
    let previousLocale = selectedLanguage
    selectedLanguage = voice.locale
    selectedVoiceId = voice.voiceId
    if previousLocale != voice.locale {
      updateSampleTextForLanguageChange(from: previousLocale, to: voice.locale)
    }
  }

  public func selectModel(_ model: TextToSpeechModelOption) {
    guard selectedModel != model else { return }
    stopPlayback()
    selectedModel = model
    if !model.supportedUiDelegates.contains(selectedDelegate) {
      selectedDelegate = model.defaultDelegate
    }
    result = nil
    scheduleReload()
  }

  public func selectDelegate(_ delegate: TextToSpeechDelegateOption) {
    guard selectedDelegate != delegate else { return }
    stopPlayback()
    selectedDelegate = delegate
    result = nil
    scheduleReload()
  }

  public func switchToCpuDelegate() {
    if selectedDelegate == .cpu {
      scheduleReload()
    } else {
      selectDelegate(.cpu)
    }
  }

  public func setSpeakingRate(_ rate: Float) {
    let clamped = Self.clampSpeakingRate(rate)
    guard abs(speakingRate - clamped) > 0.001 else { return }
    stopPlayback()
    speakingRate = clamped
    result = nil
    scheduleReload()
  }

  public func retryInitialization() {
    scheduleReload()
  }

  public func triggerSpeak() {
    guard canSynthesize else { return }
    activeTask?.cancel()
    generation &+= 1
    let scheduledGen = generation
    activeTask = Task { [weak self] in
      guard let self, !Task.isCancelled, self.generation == scheduledGen else { return }
      await self.synthesize(playAudio: true)
    }
  }

  public func triggerStream() {
    guard canSynthesize else { return }
    activeTask?.cancel()
    generation &+= 1
    let scheduledGen = generation
    activeTask = Task { [weak self] in
      guard let self, !Task.isCancelled, self.generation == scheduledGen else { return }
      await self.synthesizeStreaming(playAudio: true)
    }
  }

  public func replay() {
    guard let result, !result.samples.isEmpty, !isBusy else { return }
    stopPlayback()
    startSingleBufferPlayback(samples: result.samples, sampleRateHz: result.sampleRateHz)
  }

  public func stop() {
    generation &+= 1
    activeTask?.cancel()
    activeTask = nil
    stopPlayback()
    if isSynthesizing {
      isSynthesizing = false
      isStreaming = false
      Task {
        await helper.cancel()
      }
    }
  }

  // MARK: - Awaitable Operations (for Tests & Validation Hosts)

  /// Loads or reloads the Text-to-Speech engine with the current configuration and awaits completion.
  @discardableResult
  public func loadEngine() async -> Bool {
    stopPlayback()
    generation &+= 1
    let currentGen = generation
    let model = selectedModel
    let delegate = selectedDelegate
    let rate = speakingRate

    isModelLoading = true
    isSynthesizing = false
    isStreaming = false
    isReady = false
    errorMessage = nil
    isGpuError = false

    do {
      let info = try await helper.load(
        model: model,
        delegate: delegate,
        speakingRate: rate
      )
      guard generation == currentGen else { return false }
      modelLoadTimeMs = info.modelLoadTimeMs
      applyLoadedVoices(info.voices)
      isModelLoading = false
      isReady = true
      return true
    } catch let error as TextToSpeechError {
      guard generation == currentGen else { return false }
      isModelLoading = false
      isReady = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return false
    } catch {
      guard generation == currentGen else { return false }
      isModelLoading = false
      isReady = false
      errorMessage = error.localizedDescription
      isGpuError = delegate == .gpu
      return false
    }
  }

  /// Updates configuration fields in a single batch and reloads the engine cleanly.
  @discardableResult
  public func configure(
    model: TextToSpeechModelOption? = nil,
    delegate: TextToSpeechDelegateOption? = nil,
    speakingRate: Float? = nil,
    voiceId: String? = nil
  ) async -> Bool {
    activeTask?.cancel()
    activeTask = nil
    generation &+= 1
    stopPlayback()

    var needsReload = !isReady
    if let model, selectedModel != model {
      selectedModel = model
      needsReload = true
    }
    if let delegate, selectedDelegate != delegate {
      selectedDelegate = delegate
      needsReload = true
    }
    if let speakingRate {
      let clamped = Self.clampSpeakingRate(speakingRate)
      if abs(self.speakingRate - clamped) > 0.001 {
        self.speakingRate = clamped
        needsReload = true
      }
    }

    if needsReload {
      result = nil
      let loaded = await loadEngine()
      guard loaded else { return false }
    }

    if let voiceId, !voiceId.isEmpty {
      selectVoice(voiceId)
    }
    return true
  }

  /// Synthesizes the current `textToSynthesize` in unary mode and awaits completion.
  ///
  /// Defaults `playAudio` to `false` for deterministic headless tests and validation harnesses;
  /// UI actions (`triggerSpeak()`) pass `playAudio: true` for one-tap synthesis + auto-play.
  @discardableResult
  public func synthesize(playAudio: Bool = false) async -> TextToSpeechSynthesisResult? {
    let trimmed = textToSynthesize.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !isBusy, isReady, !trimmed.isEmpty else { return nil }

    stopPlayback()
    generation &+= 1
    let currentGen = generation
    let voiceId = selectedVoice?.voiceId
    let locale = selectedVoice?.locale

    isSynthesizing = true
    isStreaming = false
    streamedChunkCount = 0
    streamedTtfaMs = nil
    errorMessage = nil
    isGpuError = false

    do {
      let synthesis = try await helper.synthesize(
        text: trimmed,
        voiceId: voiceId,
        locale: locale
      )
      guard generation == currentGen else { return nil }
      isSynthesizing = false
      result = synthesis
      if playAudio {
        startSingleBufferPlayback(samples: synthesis.samples, sampleRateHz: synthesis.sampleRateHz)
      }
      return synthesis
    } catch is CancellationError {
      if generation == currentGen {
        isSynthesizing = false
      }
      return nil
    } catch let error as TextToSpeechError {
      guard generation == currentGen else { return nil }
      isSynthesizing = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isSynthesizing = false
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  /// Synthesizes the current `textToSynthesize` in clause-by-clause streaming mode and awaits completion.
  ///
  /// Defaults `playAudio` to `false` for deterministic headless tests and validation harnesses;
  /// UI actions (`triggerStream()`) pass `playAudio: true` for live streaming playback.
  @discardableResult
  public func synthesizeStreaming(playAudio: Bool = false) async -> TextToSpeechSynthesisResult? {
    let trimmed = textToSynthesize.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !isBusy, isReady, !trimmed.isEmpty else { return nil }

    stopPlayback()
    generation &+= 1
    let currentGen = generation
    let voiceId = selectedVoice?.voiceId
    let locale = selectedVoice?.locale

    isSynthesizing = true
    isStreaming = true
    streamedChunkCount = 0
    streamedTtfaMs = nil
    errorMessage = nil
    isGpuError = false

    let playbackSessionToken = playAudio ? audioPlayer.beginStreamingSession() : 0

    do {
      let synthesis = try await helper.synthesizeStream(
        text: trimmed,
        voiceId: voiceId,
        locale: locale
      ) { [weak self] chunk in
        await MainActor.run {
          guard let self, self.generation == currentGen else { return }
          self.streamedChunkCount += 1
          if self.streamedTtfaMs == nil {
            self.streamedTtfaMs = chunk.elapsedMs
          }
          if playAudio && !chunk.samples.isEmpty {
            let started = self.audioPlayer.enqueueStreamingChunk(
              samples: chunk.samples,
              sampleRateHz: chunk.sampleRateHz,
              isFinal: chunk.isFinal,
              sessionToken: playbackSessionToken
            ) { [weak self] in
              guard let self, self.generation == currentGen else { return }
              self.isPlaying = false
              self.playbackProgress = 0.0
            }
            if started {
              self.isPlaying = true
            }
          }
        }
      }
      guard generation == currentGen else { return nil }
      isSynthesizing = false
      isStreaming = false
      result = synthesis
      if !playAudio {
        isPlaying = false
      }
      return synthesis
    } catch is CancellationError {
      if generation == currentGen {
        isSynthesizing = false
        isStreaming = false
        stopPlayback()
      }
      return nil
    } catch let error as TextToSpeechError {
      guard generation == currentGen else { return nil }
      isSynthesizing = false
      isStreaming = false
      stopPlayback()
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isSynthesizing = false
      isStreaming = false
      stopPlayback()
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  // MARK: - Private Helpers

  private func scheduleReload() {
    activeTask?.cancel()
    generation &+= 1
    let scheduledGen = generation
    activeTask = Task { [weak self] in
      guard let self, !Task.isCancelled, self.generation == scheduledGen else { return }
      let loaded = await self.loadEngine()
      if loaded && self.autoSynthesizeOnInitialLoad && !self.hasCompletedInitialSynthesis {
        self.hasCompletedInitialSynthesis = true
        _ = await self.synthesize(playAudio: self.playAudioOnInitialAutoSynthesize)
      }
    }
  }

  private func applyLoadedVoices(_ voices: [TextToSpeechVoice]) {
    let previousLocale = selectedLanguage
    availableVoices = voices
    let uniqueLanguages = Array(Set(voices.map(\.locale)))
    availableLanguages = uniqueLanguages.sorted { lhs, rhs in
      let lhsIsUs = lhs.lowercased() == "en-us"
      let rhsIsUs = rhs.lowercased() == "en-us"
      if lhsIsUs != rhsIsUs { return lhsIsUs }
      return TextToSpeechVoice.languageDisplayName(for: lhs)
        < TextToSpeechVoice.languageDisplayName(for: rhs)
    }

    if let existingVoice = voices.first(where: { $0.voiceId == selectedVoiceId }) {
      selectedLanguage = existingVoice.locale
      selectedVoiceId = existingVoice.voiceId
    } else if let preferred = voices.first(where: { $0.voiceId == "af_heart" }) {
      selectedLanguage = preferred.locale
      selectedVoiceId = preferred.voiceId
    } else if let englishUs = availableLanguages.first(where: { $0.lowercased() == "en-us" }),
      let firstUsVoice = voices.first(where: { $0.locale == englishUs })
    {
      selectedLanguage = englishUs
      selectedVoiceId = firstUsVoice.voiceId
    } else {
      selectedLanguage = availableLanguages.first ?? ""
      selectedVoiceId = voices.first?.voiceId ?? ""
    }

    if !previousLocale.isEmpty && previousLocale != selectedLanguage {
      updateSampleTextForLanguageChange(from: previousLocale, to: selectedLanguage)
    }
  }

  private func updateSampleTextForLanguageChange(from previousLocale: String, to newLocale: String) {
    let previousPresets = TextToSpeechPreset.presets(for: previousLocale)
    let newPresets = TextToSpeechPreset.presets(for: newLocale)
    guard previousPresets != newPresets, !newPresets.isEmpty else { return }

    let trimmed = textToSynthesize.trimmingCharacters(in: .whitespacesAndNewlines)
    let matchedID =
      previousPresets.first(where: { $0.text == textToSynthesize })?.id
      ?? TextToSpeechPreset.defaults.first(where: { $0.text == textToSynthesize })?.id

    if let matchedID {
      textToSynthesize =
        newPresets.first(where: { $0.id == matchedID })?.text
        ?? newPresets[0].text
    } else if trimmed.isEmpty {
      textToSynthesize = newPresets[0].text
    }
  }

  private func startSingleBufferPlayback(samples: [Float], sampleRateHz: Int) {
    let durationSec = sampleRateHz > 0 ? Double(samples.count) / Double(sampleRateHz) : 0.0
    let started = audioPlayer.play(samples: samples, sampleRateHz: sampleRateHz) { [weak self] in
      guard let self else { return }
      self.playbackProgressTask?.cancel()
      self.playbackProgressTask = nil
      self.isPlaying = false
      self.playbackProgress = 0.0
    }
    guard started else {
      isPlaying = false
      playbackProgress = 0.0
      return
    }

    isPlaying = true
    playbackProgress = 0.0
    playbackProgressTask?.cancel()
    guard durationSec > 0 else { return }
    let start = ContinuousClock.now
    playbackProgressTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(45))
        guard let self, self.isPlaying else { break }
        let elapsed = start.duration(to: .now)
        let elapsedSec =
          Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        let fraction = min(max(elapsedSec / durationSec, 0.0), 1.0)
        self.playbackProgress = fraction
        if fraction >= 1.0 {
          break
        }
      }
    }
  }

  private func stopPlayback() {
    playbackProgressTask?.cancel()
    playbackProgressTask = nil
    audioPlayer.stop()
    isPlaying = false
    playbackProgress = 0.0
  }

  private static func clampSpeakingRate(_ rate: Float) -> Float {
    let clamped = min(max(rate, minSpeakingRate), maxSpeakingRate)
    return (clamped * 20.0).rounded() / 20.0
  }
}

// MARK: - Lazy AVAudioEngine Playback Controller

@MainActor
private final class AudioPlaybackController {
  private var engine: AVAudioEngine?
  private var playerNode: AVAudioPlayerNode?
  private var connectedSampleRate: Double = 0
  private var sessionToken: UInt64 = 0

  func beginStreamingSession() -> UInt64 {
    stop()
    sessionToken &+= 1
    return sessionToken
  }

  func play(
    samples: [Float],
    sampleRateHz: Int,
    onComplete: @escaping @MainActor () -> Void
  ) -> Bool {
    stop()
    sessionToken &+= 1
    let token = sessionToken
    return schedule(
      samples: samples,
      sampleRateHz: sampleRateHz,
      isFinal: true,
      expectedToken: token,
      onComplete: onComplete
    )
  }

  func enqueueStreamingChunk(
    samples: [Float],
    sampleRateHz: Int,
    isFinal: Bool,
    sessionToken expectedToken: UInt64,
    onComplete: @escaping @MainActor () -> Void
  ) -> Bool {
    guard expectedToken == sessionToken else { return false }
    return schedule(
      samples: samples,
      sampleRateHz: sampleRateHz,
      isFinal: isFinal,
      expectedToken: expectedToken,
      onComplete: onComplete
    )
  }

  func stop() {
    sessionToken &+= 1
    playerNode?.stop()
  }

  private func schedule(
    samples: [Float],
    sampleRateHz: Int,
    isFinal: Bool,
    expectedToken: UInt64,
    onComplete: @escaping @MainActor () -> Void
  ) -> Bool {
    guard !samples.isEmpty else { return false }
    let rate = Double(sampleRateHz > 0 ? sampleRateHz : 24_000)
    guard ensureEngineReady(sampleRate: rate), let node = playerNode else {
      return false
    }

    guard
      let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: rate,
        channels: 1,
        interleaved: false
      ),
      let buffer = AVAudioPCMBuffer(
        pcmFormat: format,
        frameCapacity: AVAudioFrameCount(samples.count)
      ),
      let channelData = buffer.floatChannelData?[0]
    else {
      return false
    }

    buffer.frameLength = AVAudioFrameCount(samples.count)
    for index in 0..<samples.count {
      let value = samples[index]
      channelData[index] = value.isFinite ? max(-1.0, min(1.0, value)) : 0.0
    }

    node.scheduleBuffer(buffer) { [weak self] in
      guard isFinal else { return }
      Task { @MainActor [weak self] in
        guard let self, self.sessionToken == expectedToken else { return }
        onComplete()
      }
    }

    if !node.isPlaying {
      node.play()
    }
    return true
  }

  private func ensureEngineReady(sampleRate: Double) -> Bool {
    #if os(iOS)
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default)
      try session.setActive(true)
    } catch {
      // Continue attempting engine start; headless environments may decline session activation.
    }
    #endif

    let audioEngine: AVAudioEngine
    let node: AVAudioPlayerNode
    if let existingEngine = engine, let existingNode = playerNode {
      audioEngine = existingEngine
      node = existingNode
    } else {
      let newEngine = AVAudioEngine()
      let newNode = AVAudioPlayerNode()
      newEngine.attach(newNode)
      engine = newEngine
      playerNode = newNode
      audioEngine = newEngine
      node = newNode
    }

    if abs(connectedSampleRate - sampleRate) > 0.5 {
      guard
        let format = AVAudioFormat(
          commonFormat: .pcmFormatFloat32,
          sampleRate: sampleRate,
          channels: 1,
          interleaved: false
        )
      else {
        return false
      }
      if audioEngine.isRunning {
        node.stop()
        audioEngine.stop()
      }
      audioEngine.disconnectNodeOutput(node)
      audioEngine.connect(node, to: audioEngine.mainMixerNode, format: format)
      connectedSampleRate = sampleRate
    }

    if !audioEngine.isRunning {
      do {
        try audioEngine.start()
      } catch {
        return false
      }
    }
    return true
  }
}
