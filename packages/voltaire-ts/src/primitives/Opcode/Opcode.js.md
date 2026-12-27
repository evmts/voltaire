---

## title: "Opcode.js"

# Opcode.js

EVM opcode namespace providing constants, metadata, and bytecode analysis utilities.

## Namespace

```typescript
Opcode(value: number): BrandedOpcode
```

Identity function for type branding. Returns branded opcode.

**Parameters:**

- `value`: Byte value (0x00-0xFF)

**Returns:** BrandedOpcode

## Constants

### Arithmetic (0x00-0x0b)

- [STOP](./constants.js.md#stop) = 0x00
- [ADD](./constants.js.md#add) = 0x01
- [MUL](./constants.js.md#mul) = 0x02
- [SUB](./constants.js.md#sub) = 0x03
- [DIV](./constants.js.md#div) = 0x04
- [SDIV](./constants.js.md#sdiv) = 0x05
- [MOD](./constants.js.md#mod) = 0x06
- [SMOD](./constants.js.md#smod) = 0x07
- [ADDMOD](./constants.js.md#addmod) = 0x08
- [MULMOD](./constants.js.md#mulmod) = 0x09
- [EXP](./constants.js.md#exp) = 0x0a
- [SIGNEXTEND](./constants.js.md#signextend) = 0x0b

### Comparison & Bitwise (0x10-0x1d)

- [LT](./constants.js.md#lt), [GT](./constants.js.md#gt), [SLT](./constants.js.md#slt), [SGT](./constants.js.md#sgt)
- [EQ](./constants.js.md#eq), [ISZERO](./constants.js.md#iszero)
- [AND](./constants.js.md#and), [OR](./constants.js.md#or), [XOR](./constants.js.md#xor), [NOT](./constants.js.md#not)
- [BYTE](./constants.js.md#byte)
- [SHL](./constants.js.md#shl), [SHR](./constants.js.md#shr), [SAR](./constants.js.md#sar)

### Crypto (0x20)

- [KECCAK256](./constants.js.md#keccak256) = 0x20

### Environment (0x30-0x3f)

- [ADDRESS](./constants.js.md#address), [BALANCE](./constants.js.md#balance), [ORIGIN](./constants.js.md#origin), [CALLER](./constants.js.md#caller)
- [CALLVALUE](./constants.js.md#callvalue), [CALLDATALOAD](./constants.js.md#calldataload), [CALLDATASIZE](./constants.js.md#calldatasize), [CALLDATACOPY](./constants.js.md#calldatacopy)
- [CODESIZE](./constants.js.md#codesize), [CODECOPY](./constants.js.md#codecopy), [GASPRICE](./constants.js.md#gasprice)
- [EXTCODESIZE](./constants.js.md#extcodesize), [EXTCODECOPY](./constants.js.md#extcodecopy), [EXTCODEHASH](./constants.js.md#extcodehash)
- [RETURNDATASIZE](./constants.js.md#returndatasize), [RETURNDATACOPY](./constants.js.md#returndatacopy)

### Block Info (0x40-0x4a)

- [BLOCKHASH](./constants.js.md#blockhash), [COINBASE](./constants.js.md#coinbase), [TIMESTAMP](./constants.js.md#timestamp), [NUMBER](./constants.js.md#number)
- [DIFFICULTY](./constants.js.md#difficulty), [GASLIMIT](./constants.js.md#gaslimit), [CHAINID](./constants.js.md#chainid)
- [SELFBALANCE](./constants.js.md#selfbalance), [BASEFEE](./constants.js.md#basefee)
- [BLOBHASH](./constants.js.md#blobhash), [BLOBBASEFEE](./constants.js.md#blobbasefee)

### Stack/Memory/Storage (0x50-0x5e)

- [POP](./constants.js.md#pop), [MLOAD](./constants.js.md#mload), [MSTORE](./constants.js.md#mstore), [MSTORE8](./constants.js.md#mstore8)
- [SLOAD](./constants.js.md#sload), [SSTORE](./constants.js.md#sstore)
- [JUMP](./constants.js.md#jump), [JUMPI](./constants.js.md#jumpi), [JUMPDEST](./constants.js.md#jumpdest)
- [PC](./constants.js.md#pc), [MSIZE](./constants.js.md#msize), [GAS](./constants.js.md#gas)
- [TLOAD](./constants.js.md#tload), [TSTORE](./constants.js.md#tstore), [MCOPY](./constants.js.md#mcopy)
- [PUSH0](./constants.js.md#push0) = 0x5f

### PUSH (0x60-0x7f)

[PUSH1](./constants.js.md#push) through [PUSH32](./constants.js.md#push) - Push 1-32 bytes

### DUP (0x80-0x8f)

[DUP1](./constants.js.md#dup) through [DUP16](./constants.js.md#dup) - Duplicate stack items

### SWAP (0x90-0x9f)

[SWAP1](./constants.js.md#swap) through [SWAP16](./constants.js.md#swap) - Swap stack items

### LOG (0xa0-0xa4)

[LOG0](./constants.js.md#log) through [LOG4](./constants.js.md#log) - Emit logs with 0-4 topics

### System (0xf0-0xff)

- [CREATE](./constants.js.md#create), [CREATE2](./constants.js.md#create2)
- [CALL](./constants.js.md#call), [CALLCODE](./constants.js.md#callcode), [DELEGATECALL](./constants.js.md#delegatecall), [STATICCALL](./constants.js.md#staticcall)
- [AUTH](./constants.js.md#auth), [AUTHCALL](./constants.js.md#authcall) (EIP-3074)
- [RETURN](./constants.js.md#return), [REVERT](./constants.js.md#revert)
- [INVALID](./constants.js.md#invalid), [SELFDESTRUCT](./constants.js.md#selfdestruct)

## Metadata

### [Opcode.info(opcode)](./info.js.md)

```typescript
info(opcode: BrandedOpcode): Info | undefined
```
Get opcode metadata (gas cost, stack requirements, name).

### [Opcode.name(opcode)](./name.js.md)

```typescript
name(opcode: BrandedOpcode): string
```
Get opcode name. Returns "UNKNOWN" if invalid.

### [Opcode.isValid(opcode)](./isValid.js.md)

```typescript
isValid(opcode: number): opcode is BrandedOpcode
```
Check if opcode is defined.

## Category Checks

### [Opcode.isPush(opcode)](./isPush.js.md)

```typescript
isPush(opcode: BrandedOpcode): boolean
```
Check if PUSH0-PUSH32.

### [Opcode.isDup(opcode)](./isDup.js.md)

```typescript
isDup(opcode: BrandedOpcode): boolean
```
Check if DUP1-DUP16.

### [Opcode.isSwap(opcode)](./isSwap.js.md)

```typescript
isSwap(opcode: BrandedOpcode): boolean
```
Check if SWAP1-SWAP16.

### [Opcode.isLog(opcode)](./isLog.js.md)

```typescript
isLog(opcode: BrandedOpcode): boolean
```
Check if LOG0-LOG4.

### [Opcode.isJump(opcode)](./isJump.js.md)

```typescript
isJump(opcode: BrandedOpcode): boolean
```
Check if JUMP or JUMPI.

### [Opcode.isTerminating(opcode)](./isTerminating.js.md)

```typescript
isTerminating(opcode: BrandedOpcode): boolean
```
Check if terminates execution (STOP, RETURN, REVERT, INVALID, SELFDESTRUCT).

## PUSH Operations

### [Opcode.pushBytes(opcode)](./pushBytes.js.md)

```typescript
pushBytes(opcode: BrandedOpcode): number | undefined
```
Get number of bytes pushed (0-32). Returns undefined if not PUSH.

### [Opcode.pushOpcode(bytes)](./pushOpcode.js.md)

```typescript
pushOpcode(bytes: number): BrandedOpcode
```
Get PUSH opcode for byte count (0-32).

**Throws:** If bytes not in 0-32 range

## DUP/SWAP/LOG Operations

### [Opcode.dupPosition(opcode)](./dupPosition.js.md)

```typescript
dupPosition(opcode: BrandedOpcode): number | undefined
```
Get DUP position (1-16). Returns undefined if not DUP.

### [Opcode.swapPosition(opcode)](./swapPosition.js.md)

```typescript
swapPosition(opcode: BrandedOpcode): number | undefined
```
Get SWAP position (1-16). Returns undefined if not SWAP.

### [Opcode.logTopics(opcode)](./logTopics.js.md)

```typescript
logTopics(opcode: BrandedOpcode): number | undefined
```
Get LOG topic count (0-4). Returns undefined if not LOG.

## Bytecode Parsing

### [Opcode.parse(bytecode)](./parse.js.md)

```typescript
parse(bytecode: Uint8Array): Instruction[]
```
Parse bytecode into instructions with offsets and immediate data.

### [Opcode.format(instruction)](./format.js.md)

```typescript
format(instruction: Instruction): string
```
Format instruction to human-readable string.

### [Opcode.disassemble(bytecode)](./disassemble.js.md)

```typescript
disassemble(bytecode: Uint8Array): string[]
```
Disassemble bytecode to formatted strings.

## Jump Destination Analysis

### [Opcode.jumpDests(bytecode)](./jumpDests.js.md)

```typescript
jumpDests(bytecode: Uint8Array): Set<number>
```
Find all valid JUMPDEST locations.

### [Opcode.isValidJumpDest(bytecode, offset)](./isValidJumpDest.js.md)

```typescript
isValidJumpDest(bytecode: Uint8Array, offset: number): boolean
```
Check if offset is valid jump destination.

## Example

```javascript
import { Opcode } from "./Opcode.js";

// Get opcode info
const info = Opcode.info(Opcode.ADD);
console.log(info.name); // "ADD"
console.log(info.gasCost); // 3
console.log(info.stackInputs); // 2

// Category checks
Opcode.isPush(Opcode.PUSH1); // true
Opcode.isJump(Opcode.JUMP); // true

// Parse bytecode
const bytecode = new Uint8Array([0x60, 0x01, 0x60, 0x02, 0x01]);
const instructions = Opcode.parse(bytecode);
// [
//   { offset: 0, opcode: PUSH1, immediate: [0x01] },
//   { offset: 2, opcode: PUSH1, immediate: [0x02] },
//   { offset: 4, opcode: ADD }
// ]

// Disassemble
const asm = Opcode.disassemble(bytecode);
console.log(asm.join("\n"));
// 0x0000: PUSH1 0x01
// 0x0002: PUSH1 0x02
// 0x0004: ADD

// Jump analysis
const code = new Uint8Array([0x5b, 0x60, 0x01, 0x5b]);
const dests = Opcode.jumpDests(code); // Set { 0, 3 }
```

## Implementation

- Pure data namespace pattern
- No instance methods (operates on numbers)
- All functions use opcode as first parameter
- Tree-shakable exports
