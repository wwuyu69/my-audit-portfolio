// 运行期兼容层：Node 16 未暴露部分 Web 平台全局对象，而依赖链中的 HTTP 客户端在加载时即引用它们。
// 仅补齐缺失的全局对象，不改变任何被审合约或测试逻辑。
const { ReadableStream, WritableStream, TransformStream } = require('stream/web');
const { Blob } = require('buffer');
const { MessageChannel, MessagePort } = require('worker_threads');

class AuditFile extends Blob {
  constructor(parts, name, options) {
    super(parts, options);
    this.name = String(name === undefined ? '' : name);
    this.lastModified = (options && options.lastModified) || Date.now();
  }
}

const fill = {
  ReadableStream,
  WritableStream,
  TransformStream,
  Blob,
  File: AuditFile,
  MessageChannel,
  MessagePort,
};

for (const [name, value] of Object.entries(fill)) {
  if (typeof globalThis[name] === 'undefined' || globalThis[name] === undefined) {
    try {
      globalThis[name] = value;
    } catch (e) {
      // 只读全局对象时忽略；Node 后续版本已内置
    }
  }
}
