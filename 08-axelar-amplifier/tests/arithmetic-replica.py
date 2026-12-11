#!/usr/bin/env python3
"""
算术等价复现（非合约执行）
目的：在没有 Rust 工具链的环境里，用逐行等价实现验证 M2 清单里可判定的边界行为。
每个函数都标注它镜像的 Rust 源码位置，语义（整数除法、取整方向、比较符）逐条对齐。
输出写入 20-evidence/m2-arithmetic-replica.txt（UTF-8），避免控制台代码页干扰。
"""
import hashlib
import io
import sys
from dataclasses import dataclass, field
from typing import Dict, List, Optional

OUT = io.StringIO()

def emit(*args) -> None:
    print(*args, file=OUT)

# ---------------------------------------------------------------- 1. Threshold
# 源: packages/axelar-wasm-std/src/threshold.rs:58-98 (Threshold::try_from)
#     packages/axelar-wasm-std/src/threshold.rs:126-144 (MajorityThreshold::try_from)
class ThresholdErr(Exception):
    pass

@dataclass(frozen=True)
class Threshold:
    numerator: int
    denominator: int

def threshold_try_from(num: int, den: int) -> Threshold:
    if num == 0 or den == 0:                 # nonempty::Uint64::try_from
        raise ThresholdErr("InvalidParameter(0)")
    if num > den:
        raise ThresholdErr("OutOfInterval")
    return Threshold(num, den)

def majority_try_from(num: int, den: int) -> Threshold:
    t = threshold_try_from(num, den)
    # 严格镜像: if numerator <= denominator.checked_div(2) { NoMajority }
    if t.numerator <= t.denominator // 2:
        raise ThresholdErr("NoMajority")
    return t

# ---------------------------------------------------------------- 2. Snapshot
# 源: packages/axelar-wasm-std/src/snapshot.rs:22-45
def mul_ceil(total: int, t: Threshold) -> int:
    return (total * t.numerator + t.denominator - 1) // t.denominator

def snapshot_quorum(total_weight: int, t: Threshold) -> int:
    q = mul_ceil(total_weight, t)
    assert q > 0, "violated invariant: quorum is zero"
    return q

# ---------------------------------------------------------------- 3. WeightedPoll
# 源: packages/axelar-wasm-std/src/voting.rs (cast_vote / finish / status / Tallies::consensus)
def new_poll(poll_size: int, expires_at: int, quorum: int, participants: Dict[str, int]) -> dict:
    return {
        "poll_size": poll_size,
        "expires_at": expires_at,
        "quorum": quorum,
        "participation": {a: {"weight": w, "voted": False} for a, w in participants.items()},
        "tallies": {},
        "finished": False,
    }

def cast_vote(p: dict, block_height: int, sender: str, votes: List[str]) -> None:
    part = p["participation"].get(sender)
    if part is None:
        raise ValueError("NotParticipant")
    if block_height >= p["expires_at"]:       # 注意: >=
        raise ValueError("PollExpired")
    if len(votes) != p["poll_size"]:
        raise ValueError("InvalidVoteSize")
    if part["voted"]:
        raise ValueError("AlreadyVoted")
    for v in votes:
        p["tallies"][v] = min(p["tallies"].get(v, 0) + part["weight"], 2**128 - 1)  # saturating_add
    part["voted"] = True

def finish(p: dict, block_height: int) -> None:
    if p["finished"]:
        raise ValueError("PollNotInProgress")
    if block_height < p["expires_at"]:
        raise ValueError("PollNotEnded")
    p["finished"] = True

def status(p: dict, h: int) -> str:
    if p["finished"]:
        return "Finished"
    return "Expired" if h >= p["expires_at"] else "InProgress"

def consensus(p: dict) -> Optional[str]:
    for vote, tally in p["tallies"].items():   # find_map：依赖迭代顺序
        if tally >= p["quorum"]:
            return vote
    return None

# ---------------------------------------------------------------- 4. SigningSession
# 源: contracts/multisig/src/signing.rs:41-91
def session_completes(threshold: int, signatures: Dict[str, int], participants: Dict[str, int]) -> bool:
    weight = sum(participants[a] for a in signatures.keys())   # 键去重
    return weight >= threshold

def session_signature_allowed(expires_at: int, block_height: int) -> bool:
    return not (expires_at < block_height)                     # 注意: <

# ---------------------------------------------------------------- 5. VerifierSet id
# 源: contracts/multisig/src/verifier_set.rs:49-69
def verifier_set_id(signers, threshold: int, created_at: int) -> str:
    h = hashlib.sha3_256()
    h.update(len(signers).to_bytes(8, "big"))
    for addr, pubkey, weight in signers:
        h.update(addr.encode())
        h.update(pubkey)
        h.update(weight.to_bytes(16, "big"))
    h.update(threshold.to_bytes(16, "big"))
    h.update(created_at.to_bytes(8, "big"))
    return h.hexdigest()

# ================================================================ 执行
def section(title: str) -> None:
    emit("\n" + "=" * 74)
    emit(title)
    emit("=" * 74)

section("T1  Threshold / MajorityThreshold 边界（E-01 防御面）")
emit(f"{'num/den':>18} {'Threshold':>20} {'MajorityThreshold':>20}")
for n, d in [(1, 2), (50, 100), (51, 100), (5000001, 10000000), (2, 3), (1, 1), (3, 7), (0, 5), (5, 0), (6, 5)]:
    try:
        threshold_try_from(n, d); t = "ok"
    except ThresholdErr as e:
        t = str(e)
    try:
        majority_try_from(n, d); m = "ok"
    except ThresholdErr as e:
        m = str(e)
    emit(f"{f'{n}/{d}':>18} {t:>20} {m:>20}")
emit("")
emit("判读: 下界钉在『严格大于 50%』，1/1000000 这类低阈值在反序列化阶段即被拒。")
emit("      但只保证 >50%，不保证『多验证者共同签署』——单一实体持有 >50% 权重即可独立通过。")

section("T2  法定人数取整（mul_ceil）")
t23 = majority_try_from(2, 3)
emit("threshold = 2/3")
emit(f"{'total_weight':>14} {'quorum':>8} {'2/3 精确值':>14}")
for total in [1, 2, 3, 4, 5, 7, 10, 100, 1001]:
    emit(f"{total:>14} {snapshot_quorum(total, t23):>8} {total*2/3:>14.4f}")
emit("")
emit("判读: 向上取整；total=1 时 quorum=1，阈值退化为单点决策。")

section("T3  WeightedPoll.cast_vote / finish 守卫（TM-07/08/11/12）")
probes = [
    ("非参与者投票", lambda p: cast_vote(p, 50, "stranger", ["Succeeded", "Succeeded"])),
    ("票数不符 1!=2", lambda p: cast_vote(p, 50, "v1", ["Succeeded"])),
    ("到期前 h=99", lambda p: cast_vote(p, 99, "v1", ["Succeeded", "Succeeded"])),
    ("到期点 h=100", lambda p: cast_vote(p, 100, "v1", ["Succeeded", "Succeeded"])),
    ("到期后 h=101", lambda p: cast_vote(p, 101, "v1", ["Succeeded", "Succeeded"])),
    ("结算前 finish(99)", lambda p: finish(p, 99)),
]
for name, fn in probes:
    p = new_poll(2, 100, 7, {"v1": 4, "v2": 3})
    try:
        fn(p); emit(f"  {name:<20} -> 接受")
    except ValueError as e:
        emit(f"  {name:<20} -> 拒绝 ({e})")

p_dup = new_poll(2, 100, 7, {"v1": 4, "v2": 3})
cast_vote(p_dup, 10, "v1", ["Succeeded", "NotFound"])
try:
    cast_vote(p_dup, 11, "v1", ["Failed", "Failed"])
    emit(f"  {'同地址二次投票':<20} -> 接受 (!!)")
except ValueError as e:
    emit(f"  {'同地址二次投票':<20} -> 拒绝 ({e})")

p_end = new_poll(2, 100, 7, {"v1": 4, "v2": 3})
finish(p_end, 100)
try:
    finish(p_end, 101)
    emit(f"  {'二次结算':<20} -> 接受 (!!)")
except ValueError as e:
    emit(f"  {'二次结算':<20} -> 拒绝 ({e})")
emit("")
emit("判读: 四条守卫齐全 + 结算幂等拒绝 → M1 里 B-04/B-06『改票污染已结算结果』路径不可达。")

section("T4  consensus 的顺序依赖性（阈值不变量的作用）")
def consensus_demo(quorum, tallies):
    for v, w in tallies.items():
        if w >= quorum:
            return v
    return None
emit("quorum=6，两份计票内容相同、插入顺序不同：")
emit("  order A -> " + str(consensus_demo(6, {"Succeeded": 6, "Failed": 6})))
emit("  order B -> " + str(consensus_demo(6, {"Failed": 6, "Succeeded": 6})))
emit("")
emit("判读: 若阈值允许 <=50%，同一份计票的结论由插入顺序决定。")
emit("      『阈值必须 >50%』是 consensus 唯一性的前置条件，代码未显式断言该前提（隐式耦合）。")

section("T5  SigningSession 阈值 / 去重 / 过期（TM-17/18/19）")
participants = {"a": 3, "b": 3, "c": 4}
for thr in [9, 10, 11]:
    ok = session_completes(thr, participants, participants)
    emit(f"  threshold={thr:<3} 全签(3+3+4=10) -> {'完成' if ok else '未完成'}")
emit(f"  同一地址重复放入 map 后键数 -> {len({'a': 3, 'a': 3})}（去重生效，权重不翻倍）")
emit(f"  expires_at=100, 提签名 h=100 -> {'允许' if session_signature_allowed(100, 100) else '拒绝'}")
emit(f"  expires_at=100, 提签名 h=101 -> {'允许' if session_signature_allowed(100, 101) else '拒绝'}")
emit("")
emit("判读: poll 用 '>=' 判过期，multisig 用 '<' 判未过期。同一高度 100：poll 拒绝投票，")
emit("      multisig 仍接受签名 → 两处过期语义不一致（TM-19 的实际偏差，非致命，需记录）。")

section("T6  VerifierSet id 绑定面（TM-20 / C-02）")
signers = [("axelar1aaa", bytes.fromhex("02" + "11" * 32), 3), ("axelar1bbb", bytes.fromhex("02" + "22" * 32), 7)]
base  = verifier_set_id(signers, 10, 1000)
thr   = verifier_set_id(signers, 6, 1000)
ctime = verifier_set_id(signers, 10, 2000)
emit(f"  base                 {base[:28]}...")
emit(f"  threshold 10 -> 6    {thr[:28]}...  {'不同' if thr != base else '相同(!!)'}")
emit(f"  created_at 1000->2000 {ctime[:28]}...  {'不同' if ctime != base else '相同(!!)'}")
emit("")
emit("判读: id 覆盖 threshold 与 created_at，『同成员不同阈值』『同内容不同时刻』都会得到不同 id，")
emit("      RegisterVerifierSet 的覆盖写入不会静默替换阈值不同的集合。")

section("结论摘要")
emit("1. 阈值类型层防御成立：<50% 与 0 值在反序列化阶段被拒。")
emit("2. 法定人数向上取整；total=1 时退化为单点决策（部署面风险，非代码缺陷）。")
emit("3. poll 的到期/票数/重复投票/重复结算四条守卫全部有效，B-04/B-06 不可达。")
emit("4. consensus 唯一性依赖 >50% 不变量，代码未显式断言（隐式耦合，观察项）。")
emit("5. poll 的 '>=' 与 multisig 的 '<' 过期语义不一致，同一高度行为相反。")
emit("6. verifier set id 绑定 threshold 与 created_at，覆盖写入不可静默降级阈值。")

text = OUT.getvalue()
target = sys.argv[1] if len(sys.argv) > 1 else None
if target:
    with open(target, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)
    print("written:", target, len(text), "chars")
else:
    sys.stdout.write(text)
