import buffer from "buffer/index.js";

export const { Buffer, SlowBuffer, INSPECT_MAX_BYTES, kMaxLength } = buffer;
// Pi caps the output of commands with it; the iPad host runs none. 2^29 - 24
// is V8's limit.
export const constants = { MAX_LENGTH: kMaxLength, MAX_STRING_LENGTH: 536870888 };
export default { ...buffer, constants };
