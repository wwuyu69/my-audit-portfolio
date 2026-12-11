import { Contract, AbiCoder } from 'ethers'
const abi = ['function quoteSend(tuple(uint32 dstEid, bytes32 to, uint256 amountLD, uint256 minAmountLD, bytes extraOptions, bytes composeMsg, bytes oftCmd) _sendParam, bool _payInLzToken) view returns (tuple(uint256 nativeFee, uint256 lzTokenFee) msgFee)']
const runner = {
  getNetwork: async () => ({ chainId: 1n }),
  call: async (tx) => {
    console.log('runner.call to=', tx.to)
    return AbiCoder.defaultAbiCoder().encode(['tuple(uint256,uint256)'], [[123n, 0n]])
  }
}
try {
  const c = new Contract('0x1111111111111111111111111111111111111111', abi, runner)
  const r = await c.quoteSend({ dstEid: 30110, to: '0x' + '11'.repeat(32), amountLD: 1n, minAmountLD: 1n, extraOptions: '0x', composeMsg: '0x', oftCmd: '0x' }, false)
  console.log('OK nativeFee=', r.nativeFee.toString())
} catch (e) { console.log('FAIL:', e.constructor.name, e.message) }
