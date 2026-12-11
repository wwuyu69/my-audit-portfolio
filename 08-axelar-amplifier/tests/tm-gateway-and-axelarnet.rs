// TM-01 / TM-26 / TM-27 / TM-28
// 放置方式：复制到 contracts/gateway/tests/tm_gateway_outgoing.rs 与
//           contracts/axelarnet-gateway/tests/tm_axelarnet_execute.rs（两个文件，见下方分段）
// 只用 pub API + mock_dependencies，编译风险低。
//
// ---- 段 1：gateway 的 outgoing 消息幂等与冲突拒绝（TM-01）----
use cosmwasm_std::testing::mock_dependencies;
use gateway::state::{save_outgoing_message, load_outgoing_message};
use router_api::{address, chain_name, CrossChainId, Message};

fn sample_msg(payload_byte: u8) -> Message {
    Message {
        cc_id: CrossChainId::new(chain_name!("source-chain"), "0x1234-1").unwrap(),
        source_address: address!("source-address"),
        destination_chain: chain_name!("destination-chain"),
        destination_address: address!("destination-address"),
        payload_hash: [payload_byte; 32],
    }
}

#[test]
fn tm01_same_id_same_content_is_idempotent() {
    let mut deps = mock_dependencies();
    let msg = sample_msg(1);

    save_outgoing_message(deps.as_mut().storage, &msg.cc_id, &msg).unwrap();
    // 同 ID 同内容：必须静默成功，不产生第二份记录
    save_outgoing_message(deps.as_mut().storage, &msg.cc_id, &msg).unwrap();

    let stored = load_outgoing_message(&deps.storage, &msg.cc_id).unwrap();
    assert_eq!(stored, msg);
}

#[test]
fn tm01_same_id_different_content_is_rejected() {
    let mut deps = mock_dependencies();
    let original = sample_msg(1);
    let tampered = sample_msg(2); // 同 cc_id，不同 payload_hash

    save_outgoing_message(deps.as_mut().storage, &original.cc_id, &original).unwrap();
    let err = save_outgoing_message(deps.as_mut().storage, &tampered.cc_id, &tampered).unwrap_err();

    // 期望：MessageMismatch，且存储内容保持原样（未被覆盖）
    assert!(
        format!("{:?}", err).contains("MessageMismatch"),
        "expected MessageMismatch, got {:?}",
        err
    );
    let stored = load_outgoing_message(&deps.storage, &original.cc_id).unwrap();
    assert_eq!(stored, original, "storage must not be overwritten by a conflicting message");
}

// ---- 段 2：axelarnet-gateway 的 Approved -> Executed 单向性（TM-26/27/28）----
// 复制到 contracts/axelarnet-gateway/tests/tm_axelarnet_execute.rs 时，把下面的 use 换成：
// use axelarnet_gateway::state::{save_executable_msg, mark_as_executed, ExecutableMessage, Error};
use axelarnet_gateway::state::{mark_as_executed, save_executable_msg, Error};

#[test]
fn tm28_execute_unknown_id_is_not_approved() {
    let mut deps = mock_dependencies();
    let cc_id = CrossChainId::new(chain_name!("src"), "0xaa-0").unwrap();

    let err = mark_as_executed(deps.as_mut().storage, &cc_id, |_| Ok(())).unwrap_err();
    assert!(matches!(err, Error::MessageNotApproved(_)), "got {:?}", err);
}

#[test]
fn tm26_execute_twice_is_rejected() {
    let mut deps = mock_dependencies();
    let msg = sample_msg(3);
    save_executable_msg(deps.as_mut().storage, &msg.cc_id, msg.clone()).unwrap();

    mark_as_executed(deps.as_mut().storage, &msg.cc_id, |_| Ok(())).unwrap();
    let err = mark_as_executed(deps.as_mut().storage, &msg.cc_id, |_| Ok(())).unwrap_err();
    assert!(matches!(err, Error::MessageAlreadyExecuted(_)), "got {:?}", err);
}

#[test]
fn tm27_payload_hash_mismatch_does_not_consume_the_message() {
    let mut deps = mock_dependencies();
    let msg = sample_msg(4);
    save_executable_msg(deps.as_mut().storage, &msg.cc_id, msg.clone()).unwrap();

    // 模拟 ensure_same_payload_hash 失败
    let err = mark_as_executed(deps.as_mut().storage, &msg.cc_id, |_| {
        Err(Error::PayloadHashMismatch)
    })
    .unwrap_err();
    assert!(matches!(err, Error::PayloadHashMismatch), "got {:?}", err);

    // 关键：校验失败不得把状态推进到 Executed，必须仍可被正确 payload 执行
    mark_as_executed(deps.as_mut().storage, &msg.cc_id, |_| Ok(())).unwrap();
}
