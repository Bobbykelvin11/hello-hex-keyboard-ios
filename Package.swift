// swift-tools-version:5.9
// Lets CI run the pure-Swift unit tests with `swift test` (the app itself is built by xcodegen/xcodebuild).
import PackageDescription

let package = Package(
    name: "DictationCore",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "DictationCore", path: "Shared", sources: ["DictationAccumulator.swift", "DictationPolish.swift", "SpellCore.swift", "ReplyCore.swift", "LiveCorrect.swift", "TypingPipeline.swift", "KeyboardPrefs.swift", "Thesaurus.swift", "SmartFormat.swift", "PersonalModel.swift", "SwipeDecoder.swift", "AITools.swift", "AutoGrammar.swift", "PidginEnglish.swift", "VoiceMemory.swift", "SparkleJob.swift", "FieldWriter.swift", "KeyStore.swift", "AIFallbacks.swift", "VoiceText.swift", "OutputGuard.swift", "HexVoice.swift", "LiveGrammar.swift", "KeyLayouts.swift", "GroqSpeech.swift", "PCMRecording.swift", "GrokPolish.swift"]),
        .testTarget(name: "DictationCoreTests", dependencies: ["DictationCore"], path: "Tests/DictationCoreTests"),
    ]
)
