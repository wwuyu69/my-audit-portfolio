// TM-07 / TM-08 / TM-11 / TM-12 —— poll 生命周期守卫
// 放置方式：复制到 packages/axelar-wasm-std/tests/tm_poll_lifecycle.rs
// 说明：PollId 的构造在不同版本可能是 From<u64> 或 new(u64)，如编译报错改这一行即可。

use axelar_wasm_std::nonempty;
use axelar_wasm_std::snapshot::{Participant, Snapshot};
use axelar_wasm_std::voting::{PollId, Vote, WeightedPoll};
use axelar_wasm_std::{MajorityThreshold, Threshold};
use cosmwasm_std::{Addr, Uint128};

fn snapshot_2of3() -> Snapshot {
    let threshold = MajorityThreshold::try_from(Threshold::try_from((2u64, 3u64)).unwrap()).unwrap();
    let participants = vec![
        Participant { address: Addr::unchecked("verifier-a"), weight: nonempty::Uint128::try_from(Uint128::new(4u128)).unwrap() },
        Participant { address: Addr::unchecked("verifier-b"), weight: nonempty::Uint128::try_from(Uint128::new(3u128)).unwrap() },
        Participant { address: Addr::unchecked("verifier-c"), weight: nonempty::Uint128::try_from(Uint128::new(3u128)).unwrap() },
    ];
    Snapshot::new(threshold, nonempty::Vec::try_from(participants).unwrap())
}

fn poll() -> WeightedPoll {
    WeightedPoll::new(PollId::from(1u64), snapshot_2of3(), 100, 2)
}

// TM-11：票数与 poll 尺寸不符必须被拒（防止"只对部分消息投票"绕过）
#[test]
fn tm11_wrong_vote_size_is_rejected() {
    let p = poll();
    let err = p.cast_vote(10, &Addr::unchecked("verifier-a"), vec![Vote::SucceededOnChain]).unwrap_err();
    assert!(format!("{:?}", err).contains("InvalidVoteSize"), "got {:?}", err);
}

// TM-08：同一地址二次投票必须被拒（改票不可达）
#[test]
fn tm08_double_vote_is_rejected() {
    let p = poll()
        .cast_vote(10, &Addr::unchecked("verifier-a"), vec![Vote::SucceededOnChain, Vote::SucceededOnChain])
        .unwrap();
    let err = p
        .cast_vote(11, &Addr::unchecked("verifier-a"), vec![Vote::FailedOnChain, Vote::FailedOnChain])
        .unwrap_err();
    assert!(format!("{:?}", err).contains("AlreadyVoted"), "got {:?}", err);
}

// TM-07：非参与者投票必须被拒（权重不能凭空产生）
#[test]
fn tm07_non_participant_is_rejected() {
    let p = poll();
    let err = p
        .cast_vote(10, &Addr::unchecked("outsider"), vec![Vote::SucceededOnChain, Vote::SucceededOnChain])
        .unwrap_err();
    assert!(format!("{:?}", err).contains("NotParticipant"), "got {:?}", err);
}

// TM-12：到期比较符是 >=，到期点与到期后都不能再投票
#[test]
fn tm12_expiry_boundary_rejects_voting() {
    let before = poll()
        .cast_vote(99, &Addr::unchecked("verifier-a"), vec![Vote::SucceededOnChain, Vote::SucceededOnChain]);
    assert!(before.is_ok(), "h=expires_at-1 must be accepted");

    let at = poll()
        .cast_vote(100, &Addr::unchecked("verifier-a"), vec![Vote::SucceededOnChain, Vote::SucceededOnChain]);
    assert!(at.is_err(), "h=expires_at must be rejected (>= semantics)");

    let after = poll()
        .cast_vote(101, &Addr::unchecked("verifier-a"), vec![Vote::SucceededOnChain, Vote::SucceededOnChain]);
    assert!(after.is_err(), "h>expires_at must be rejected");
}

// TM-12：结算必须在到期之后，且不可二次结算
#[test]
fn tm12_finish_boundary_and_idempotency() {
    let p = poll();
    assert!(p.finish(99).is_err(), "cannot finish before expiry");
    let p = p.finish(100).unwrap();
    assert!(p.finish(101).is_err(), "cannot finish twice (PollNotInProgress)");
}

// TM-07：达到法定人数才产出共识；不足则 None
#[test]
fn tm07_quorum_requires_weight() {
    // 2/3 阈值，总权重 10 → quorum = 7
    let p = poll()
        .cast_vote(10, &Addr::unchecked("verifier-a"), vec![Vote::SucceededOnChain, Vote::SucceededOnChain])
        .unwrap();
    assert_eq!(p.results().0, vec![None, None], "weight 4 < quorum 7 must not reach consensus");

    let p = p
        .cast_vote(11, &Addr::unchecked("verifier-b"), vec![Vote::SucceededOnChain, Vote::SucceededOnChain])
        .unwrap();
    assert_eq!(
        p.results().0,
        vec![Some(Vote::SucceededOnChain), Some(Vote::SucceededOnChain)],
        "weight 7 >= quorum 7 must reach consensus"
    );
}

// 附加：冲突票不能同时达成共识（这是"阈值必须 >50%"带来的唯一性）
#[test]
fn tm07_conflicting_votes_cannot_both_reach_quorum() {
    let p = poll()
        .cast_vote(10, &Addr::unchecked("verifier-a"), vec![Vote::SucceededOnChain, Vote::SucceededOnChain])
        .unwrap()
        .cast_vote(11, &Addr::unchecked("verifier-b"), vec![Vote::FailedOnChain, Vote::FailedOnChain])
        .unwrap()
        .cast_vote(12, &Addr::unchecked("verifier-c"), vec![Vote::FailedOnChain, Vote::FailedOnChain])
        .unwrap();
    // Succeeded 权重 4，Failed 权重 6，quorum 7 → 两者都未达quorum
    assert_eq!(p.results().0, vec![None, None]);
}
