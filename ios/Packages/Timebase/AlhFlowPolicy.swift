// Ported from ALH-Pro-Mobile v1.1.0 Services/AlhFlowService.cs (MakeV2Config, ManagedDecisions, Threads).
import Foundation
import Darwin
import CAlhBridge

public enum AlhFlowPolicy {
    public static let OutCapBytes: Int64 = 67_108_864   // AlhFlowService.cs:19 (64 MiB)

    /// AlhFlowService.cs:44-46 — C# 层统一做去重与转场判断，内核只插帧。
    /// ManagedDecisions = ALH_F_DEDUP_OFF | ALH_F_SCENE_OFF (2 | 8 = 10).
    public static let ManagedDecisions: Int32 = Int32(ALH_F_DEDUP_OFF) | Int32(ALH_F_SCENE_OFF)

    public static let FlagDedupOn: Int32 = Int32(ALH_F_DEDUP_ON)
    public static let FlagDedupOff: Int32 = Int32(ALH_F_DEDUP_OFF)
    public static let FlagSceneOn: Int32 = Int32(ALH_F_SCENE_ON)
    public static let FlagSceneOff: Int32 = Int32(ALH_F_SCENE_OFF)
    public static let FlagDetailOn: Int32 = Int32(ALH_F_DETAIL_ON)
    public static let FlagDetailOff: Int32 = Int32(ALH_F_DETAIL_OFF)

    /// Verified native tier fingerprints (`alh_tier_fingerprint`).
    public static let ExpectedTierFingerprints: [UInt32] = [0x5E8D2BBC, 0x6EE8B03F, 0x49173343]

    public static func ClampTier(_ tier: Int) -> Int {
        min(2, max(0, tier))
    }

    /// AlhFlowService.cs:174-182
    public static func TierName(_ tier: Int) -> String {
        switch ClampTier(tier) {
        case 0: return "Lite · 最快"
        case 2: return "Pro · 高质量（较慢）"
        default: return "标准 · 均衡"
        }
    }

    /// DeviceCapabilities.AlhThreads exact pure rule (DeviceCapabilities.cs:52-61).
    public static func AlhThreads(bigCores: Int, intraThreads: Int) -> Int {
        if bigCores >= 2 {
            return min(8, max(1, bigCores >= 3 ? bigCores - 1 : bigCores))
        }
        return min(8, max(1, intraThreads))
    }

    /// AlhFlowService.Threads (AlhFlowService.cs:118-132): Clamp(AlhThreads, 1, 8),
    /// fallback Clamp(ProcessorCount - 1, 1, 8).
    public static func DefaultThreads() -> Int {
        let total = ProcessInfo.processInfo.activeProcessorCount
        var bigCores = 0
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &value, &size, nil, 0) == 0 {
            bigCores = Int(value)
        }
        if bigCores >= 2 {
            return AlhThreads(bigCores: bigCores, intraThreads: max(1, total - 1))
        }
        return min(8, max(1, total - 1))
    }

    /// Managed scene-cut threshold passed to `SceneDetector` = `SceneCut / 100.0`
    /// (VideoService.cs:884,923; default SceneCut=40 -> 0.40). It is NOT the native
    /// `scene_cut_thr` (which C# leaves at 0 because kernel scene-cut is OFF).
    public static func SceneCutThreshold(_ sceneCut: Double) -> Double {
        sceneCut / 100.0
    }

    /// Exact C# `MakeV2Config` (AlhFlowService.cs:591-612):
    /// abi_version = ALH_ABI_VERSION (2), struct_size = sizeof(AlhConfig) (60),
    /// tier = ClampTier(tier), width, height, threads = Threads (clamped 1..8),
    /// flags = ManagedDecisions (ALH_F_DEDUP_OFF | ALH_F_SCENE_OFF), scene_cut_thr = 0, dedup_thr = 0,
    /// reserved zeroed, no DETAIL override bits (tier preset governs detail).
    public static func MakeV2Config(tier: Int, width: Int, height: Int, threads: Int? = nil) -> AlhConfig {
        makeConfig(tier: tier, width: width, height: height, threads: threads)
    }

    public static func makeConfig(tier: Int, width: Int, height: Int, threads: Int? = nil) -> AlhConfig {
        var cfg = AlhConfig()
        memset(&cfg, 0, MemoryLayout<AlhConfig>.size)
        cfg.abi_version = Int32(ALH_ABI_VERSION)
        cfg.struct_size = Int32(MemoryLayout<AlhConfig>.size)
        cfg.tier = Int32(ClampTier(tier))
        cfg.width = Int32(width)
        cfg.height = Int32(height)
        let t = threads ?? DefaultThreads()
        cfg.threads = Int32(min(8, max(1, t)))
        cfg.flags = ManagedDecisions
        cfg.scene_cut_thr = 0.0
        cfg.dedup_thr = 0.0
        return cfg
    }

    /// Extended config builder for callers that explicitly want to enable native kernel dedup
    /// or native kernel scene-cut (non-default; C# production path always uses `makeConfig` above).
    /// - `kernelDedup == false` sets `ALH_F_DEDUP_OFF`, `true` sets `ALH_F_DEDUP_ON`.
    /// - `kernelSceneCut == false` sets `ALH_F_SCENE_OFF`, `true` sets `ALH_F_SCENE_ON`.
    /// - `sceneCutThr` / `dedupThr` are native gray-level thresholds (0 => native auto: 26 gray / adaptive).
    /// - `detail`: nil leaves detail to tier preset (C# behavior), true forces `ALH_F_DETAIL_ON`, false `ALH_F_DETAIL_OFF`.
    public static func makeKernelConfig(
        tier: Int, width: Int, height: Int, threads: Int? = nil,
        kernelDedup: Bool = false, kernelSceneCut: Bool = false,
        sceneCutThr: Float = 0.0, dedupThr: Float = 0.0,
        detail: Bool? = nil
    ) -> AlhConfig {
        var cfg = makeConfig(tier: tier, width: width, height: height, threads: threads)
        var flags: Int32 = kernelDedup ? FlagDedupOn : FlagDedupOff
        flags |= kernelSceneCut ? FlagSceneOn : FlagSceneOff
        if let detail = detail { flags |= detail ? FlagDetailOn : FlagDetailOff }
        cfg.flags = flags
        cfg.scene_cut_thr = sceneCutThr
        cfg.dedup_thr = dedupThr
        return cfg
    }

    public static func MakeConfig(tier: Int, width: Int, height: Int, threads: Int? = nil) -> AlhConfig {
        makeConfig(tier: tier, width: width, height: height, threads: threads)
    }

    /// AlhFlowService.cs:242-250
    public static func MaxPairFrames(_ width: Int, _ height: Int) -> Int {
        let frameBytes = Int64(width) * Int64(height) * 3 / 2
        if frameBytes <= 0 { return 1 }
        return Int(min(4096, max(1, OutCapBytes / frameBytes)))
    }

    /// AlhFlowService.cs:253-260
    public static func CanInterpPair(_ width: Int, _ height: Int, _ nk: Int) -> Bool {
        if nk <= 1 { return true }
        return Int64(nk - 1) <= Int64(MaxPairFrames(width, height))
    }

    public static func TierFingerprint(_ tier: Int) -> UInt32 {
        alh_tier_fingerprint(Int32(tier))
    }

    public static func BuildTag() -> String {
        guard let ptr = alh_build_tag() else { return "alhift" }
        return String(cString: ptr)
    }
}
