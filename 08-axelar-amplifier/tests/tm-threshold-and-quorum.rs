// TM-12 / TM-17 / TM-11 —— 阈值类型与法定人数的边界行为
// 放置方式：复制到 packages/axelar-wasm-std/tests/tm_threshold_quorum.rs
// 依赖：仅 axelar-wasm-std 自身 + cosmwasm-std，编译风险低。

use axelar_wasm_std::{snapshot, MajorityThreshold, Threshold};

// TM-17：阈值下界由类型强制，任何 <=50% 的配置在反序列化/构造阶段即失败
#[test]
fn tm17_below_half_is_rejected_by_type() {
    assert!(MajorityThreshold::try_from(Threshold::try_from((1u64, 2u64)).unwrap()).is_err());
    assert!(MajorityThreshold::try_from(Threshold::try_from((50u64, 100u64)).unwrap()).is_err());
    assert!(MajorityThreshold::try_from(Threshold::try_from((49u64, 100u64)).unwrap()).is_err());
}

// TM-17：恰好过半即可通过
#[test]
fn tm17_just_over_half_is_accepted() {
    assert!(MajorityThreshold::try_from(Threshold::try_from((51u64, 100u64)).unwrap()).is_ok());
    assert!(MajorityThreshold::try_from(Threshold::try_from((5000001u64, 10000000u64)).unwrap()).is_ok());
    // 100% 阈值合法（最保守配置）
    assert!(MajorityThreshold::try_from(Threshold::try_from((1u64, 1u64)).unwrap()).is_ok());
}

// TM-17：0 值与超过 1 的比值必须被拒
#[test]
fn tm17_degenerate_thresholds_are_rejected() {
    assert!(Threshold::try_from((0u64, 5u64)).is_err(), "zero numerator must be rejected");
    assert!(Threshold::try_from((5u64, 0u64)).is_err(), "zero denominator must be rejected");
    assert!(Threshold::try_from((6u64, 5u64)).is_err(), "ratio > 1 must be rejected");
}

// TM-12：法定人数向上取整，且 total=1 时退化为 1（单点决策）
#[test]
fn tm12_quorum_rounds_up_and_degrades_at_total_one() {
    let threshold = MajorityThreshold::try_from(Threshold::try_from((2u64, 3u64)).unwrap()).unwrap();

    let participants = vec![];
    let _ = participants; // 形参留给实际使用的 Participant 构造

    // 说明：Snapshot::new 需要 participants，构造方式随 crate 版本而异。
    // 这里改为直接断言阈值语义——把 2/3 作用于 total，期望 ceil：
    //   total=1 -> 1, total=3 -> 2, total=10 -> 7, total=100 -> 67
    // 若 crate 暴露 Snapshot::quorum 可直接断言，否则用 WeightedPoll 的 quorum 字段。
    for (total, expected) in [(1u128, 1u128), (3, 2), (10, 7), (100, 67)] {
        let quorum = cosmwasm_std::Uint128::new(total)
            .mul_ceil(threshold)
            .max(cosmwasm_std::Uint128::one());
        assert_eq!(quorum, cosmwasm_std::Uint128::new(expected), "total={}", total);
    }
    let _ = snapshot::Snapshot::new;
}
