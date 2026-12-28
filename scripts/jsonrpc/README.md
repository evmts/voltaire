# Zig JSON-RPC comparison

Run `bash scripts/jsonrpc/check.sh` from the root with Zig 0.17.1, Bun, Node 24,
curl and tar. Use a disposable environment with public GitHub and npm access.
The comparison builds a pinned evmts/json-rpc generator and both execution-apis
specifications in a temporary directory. It leaves the runtime modules alone.

Update the Voltaire specification revision with the `vendor/execution-apis` gitlink.
Update the upstream generator and its `execution-apis` gitlink together.

The test checks the method paths, public wire names and generated Zig text for
all 65 methods. It also tracks the original 24 identical checked-in wrappers
separately. Both specifications currently yield identical output from the shared
generator. Only two generated methods match Voltaire after stripping whitespace
at the ends of lines and whole-line comments. Text comparisons cannot establish
API compatibility.

The wire fixture exercises `eth_getBlockTransactionCountByNumber` in all three
implementations. Both generated versions accept a missing argument and reject
a bare JSON number. Voltaire requires exactly one argument and passes the value
through for validation by higher layers. They agree on valid tags, hex block
quantities, null and quantity responses, and the error for two arguments.
Retain both generators until the remaining methods and policy differences have
equivalent behavioral coverage.
