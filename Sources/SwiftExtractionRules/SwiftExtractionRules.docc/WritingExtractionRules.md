# Writing extraction rules

The language's complete specification: its syntax, its types, and what every operator does on every kind of JSON.

## Overview

A rule set is a ``Program``: data that a small interpreter evaluates over one JSON document, with a few string
parameters, to produce a fixed-shape value (an ``ExtractedValue``) or a named failure (an ``ExtractionFailure``). This
article is the contract. Where it is silent the behaviour is undefined, so it is deliberately specific; every choice
that could have gone another way is marked **DECISION** with the alternatives that were considered and why they lost.

Three things in the repository are meant to be read together:

- this article, the prose specification;
- the validator, ``Extractor``, which enforces the *static* half (syntax, scope, types, limits) and exists today;
- `Tests/SwiftExtractionRulesTests/Fixtures/Semantics/`, the *executable* specification: more than 300 cases, each a
  program, an input and an expected result written by hand from this article. The evaluator satisfies every one of
  the 299 value and failure cases; a case it failed would be either an evaluator bug or a defect in this article, to be
  settled here first.

The fuel costs below are part of the language: they are fixed for all of 1.x (see "Stability" in the package README). The
*default limits* are not: they are the consumer's to set, the defaults are provisional, and the one that matters most, the
default fuel, is explained under "Calibrating the fuel".

> Note: the language's types are named ``ExtractionExpression``, ``ExtractionPredicate`` and ``ExtractionNumber`` because
> Foundation declares an `Expression` and a `Predicate` of its own. Throughout this article the shorter words "expression",
> "predicate" and "number" mean those types.

### Notation in the examples

Examples use a shorthand, not the JSON syntax: `member(input, "a")` is `{"member": {"of": {"input": {}}, "name": "a"}}`.
The JSON spelling of every operator is in the grammar table. `E on D => R` reads "expression `E` over the document `D`
evaluates to `R`"; a result in brackets is a sequence, `[]` is the empty sequence, and `FAIL missing("x")` is a failure.
`input` is the whole document unless an example says otherwise.

## The model

### Values and sequences

**DECISION 1: every expression evaluates to a sequence of values, in document order; `member` of a non-object is
skipped; a repeated member name resolves to the last.**

An expression yields **zero, one or many** items, and an operator that works on one item at a time (`member`,
`element`, `parseJSON`, `trimmed`, ...) is applied to each item of its operand in order and concatenates the results.
Order is document order throughout: array elements in index order, object members in the order they were written, and
for `find` a pre-order walk. Nothing sorts.

- *The empty sequence is the normal outcome of a missing thing.* `member(input, "a")` on `{"b": 1}` is `[]`, not an
  error. An error arises only at a construct that **requires** a value and carries a label (`required`, `asURL`), or at
  `signal`.
- *Navigation skips what does not fit.* `member` of a string, an array or a number yields nothing for that item;
  `elements` of an object yields nothing; `element` past the end yields nothing. A path that does not exist is empty, so
  one program can read two spellings of the same fact with `coalesce`.
- *JSON `null` is never an item.* A `null` member, a `null` array element and a `null` document are absent. Platform
  JSON uses `null` for "no value" and rules that had to tell the two apart would be one more thing to get wrong.
- *A repeated member name resolves to the **last** one* (`{"a":"x","a":"y"}` has `a = "y"`), even if the last is `null`
  (then it is absent; the earlier value is not consulted). That is what a browser's `JSON.parse` does, and platform
  pages were written against it. **Programs** are the opposite: a repeated name in a program is refused.

Alternatives rejected: *a single value or an error* (JSONPath's "node versus list of one node" ambiguity, and every
missing field becomes a failure, which makes two-spelling fallbacks impossible); *`null` as a value* (every operator
needs a rule for it; `asString(null)` would need a failure that no label can explain); *first wins for duplicates*
(disagrees with the browser the platform was written against); *refusing duplicate members in input* (a platform
change that repeats a name would take the whole extraction down).

Member names and strings are compared as **exact Unicode scalar sequences**, with no normalisation and no case folding:
`"é"` and `"é"` are different names and different values.

### Kinds and cardinality: the static type system

Every expression has a static **type**: a *kind* and a *cardinality*.

| Kind | Meaning |
|---|---|
| `json` | a raw JSON value of any kind: everything navigation produces |
| `string`, `integer`, `boolean`, `url` | an output value, produced by a coercion |
| `record(fields)` | an output record; each field has a type |
| `list(kind)` | an output list |
| `bottom` | the kind of `signal`, which never yields; compatible with every kind |

| Cardinality | Meaning |
|---|---|
| `one` | exactly one value, always (or the evaluation ends in a failure first) |
| `optional` | zero or one |
| `many` | any number |

`one` promises most. The checker is conservative: it may call an expression `optional` that always yields, never the
reverse. **The type of the root must be `one`, and match the consumer's ``Schema``.**

Typing rules, one per operator. "json" in an operand column means kind `json` or `bottom`.

| Operator | Operands (required type) | Result type |
|---|---|---|
| `input` | none | json, optional |
| `current` | none; only in scope inside `where`, `key` or a list `element` | json, one |
| `param(name)` | `name` declared in the program | json, one |
| `literal(v)` | a string, number or boolean | json, one |
| `let(name, value, in)` | `name` not already bound; `value`, `in` any | the type of `in`; inside `in`, `ref(name)` has the type of `value` |
| `ref(name)` | `name` bound by an enclosing `let` | the type of the bound `value` |
| `member(of, name)`, `element(of, index)`, `parseJSON(of)`, `stringAfterKey(in, key)`, `trimmed(of)` | `of`: json, any cardinality | json; cardinality many if `of` is many, otherwise optional |
| `elements(of)` | json | json, many |
| `find(in, where, maxDepth)` | `in`: json; `where`: predicate | json, many |
| `first(of)` | json | json, optional |
| `filter(of, where)` | `of`: json | json; many if `of` is many, otherwise optional |
| `maxBy(of, key)` | `of`: json; `key`: number | json, optional |
| `coalesce([E...])` | at least 2, all of one kind (`bottom` agrees with any) | that kind; many if any alternative is many, else one if any is one, else optional |
| `ifExists(of, then, else)` | `of` any; `then` and `else` of one kind | that kind; the wider cardinality of the two (`many` > `optional` > `one`) |
| `signal(name)` | `name` in the consumer's declared signals | bottom, one |
| `asString(of)`, `asInteger(of)`, `asBoolean(of)` | `of`: json, at most one (not many) | string / integer / boolean, optional |
| `asURL(label, of)` | as above; `label` valid | url, optional |
| `nonEmpty(of)` | `of`: json, string or list; at most one | the same kind, optional |
| `optional(of)` | `of` at most one | the same kind, optional |
| `required(label, of)` | `of` at most one; `label` valid | the same kind, one |
| `record({name: E})` | each `name` valid; fields of any type | record of those fields, one |
| `list(over, element)` | `over`: json; `element` at most one, with `current` in scope | list of the element's kind, one |
| predicates | `equals.to` and every expression inside a predicate: json, at most one, `current` in scope | |
| numbers | `number(of)` and `memberCount(of)`: `of` json, at most one | |

An operand of the wrong kind or cardinality (for example `asString` of a `many`, or `member` of an output value) is
``ExtractionRejection/malformedProgram``. A value of the wrong type **at the output** is the schema check below.

**The output check.** The root's type must match the consumer's ``Schema``:

| Schema | The program's output must be |
|---|---|
| `.string`, `.integer`, `.boolean`, `.url` | that kind, cardinality `one` |
| `.optional(S)` (a record field or list element only) | S's kind, cardinality `one` or `optional` |
| `.record(fields)` | a record with **exactly** those fields (no extra, none missing, optional ones included), each matching |
| `.list(S)` | a list whose element kind matches `S` |

The root itself cannot be `.optional`: `run` returns a value. A mismatch is
``ExtractionRejection/outputDoesNotMatchSchema(path:)`` with a path such as `items[].url` (a dot between fields, `[]`
for "each element", empty for the root). A field the schema requires but the program wraps in neither `required` nor
`optional` has cardinality `optional` and fails with its path: **a required field must be wrapped in `required`.**

**DECISION 2: how `required`, `optional`, `list`, `coalesce` and `ifExists` interact with cardinality.**

- `required(label, of)` is the only way to turn "may be empty" into "is present or the evaluation fails". It makes
  the cardinality `one`. An empty `of` is `FAIL missing(label)`, or `FAIL wrongType(label)` if something was present but
  unusable (decision 3).
- `optional(of)` declares that emptiness is acceptable. At run time it is the identity apart from clearing the
  *unusable* mark (below); statically it makes the cardinality `optional`, so it can sit where the schema says
  `.optional`. A coercion is already `optional`, so `optional` is redundant in the checker and kept for the reader
  (a deliberate redundancy, decided during the design of the language).
- `list(over, element)` is always `one`: an empty `over` is an empty list, which is a value. To make an empty list a
  failure, wrap it: `required("items", nonEmpty(list(...)))`. An `element` that is empty for an item is **skipped**;
  an `element` that fails (`required`, `asURL`, `signal`) ends the whole evaluation, it does not skip the item.
- `coalesce` returns the first alternative that yields **at least one** item. An alternative yielding the empty
  *array* `[]` is non-empty (one item, an array), so it stops the search; its `elements` is then empty. To fall back
  when an array is empty, test its elements, not the array.
- `ifExists(of, then, else)` tests whether `of` yields at least one item (`false`, `0`, `""` and `[]` all exist; `null` and
  a missing member do not). Only `of` and the chosen branch are evaluated. The untaken branch costs nothing and cannot
  fail.

Alternatives rejected: *`optional` as a type conversion* (nothing to convert); *`list` of an empty `over` being empty*
(then "no items" and "an empty list" are the same thing and a rule cannot tell the platform's empty carousel from an
absent one); *`coalesce` skipping alternatives that yield an empty array* (a special case for one JSON kind, and it
removes the way to tell absent from empty, which the design's tests require).

### The unusable mark

A coercion (`asString`, `asInteger`, `asBoolean`) applied to a value of the wrong JSON kind yields the empty sequence
**and marks the result *unusable***. The mark exists so that a type mismatch can be named where, and only where, a label
is in scope: `required` reports `FAIL wrongType(label)` for an empty result that carries the mark and `FAIL
missing(label)` for one that does not. The mark travels:

- `coalesce`: if no alternative yields, the result is unusable if **any** alternative's result was;
- `ifExists`, `let` and `ref`: the mark of the chosen branch, the body, or the bound value;
- `nonEmpty`: an empty operand passes its mark through; a present-but-empty string, array or object gives an empty
  result with **no** mark (it is absent, not wrong);
- `optional` clears it; everything else has none.

`asURL` does not use the mark; see its entry.

## Operator reference

Every entry gives the operands, the result type, the behaviour on each kind of JSON, when the result is empty and when it
is a failure (and which), the fuel cost, and examples. All costs are in the **fuel table** at the end of this section;
"cost" here only names the charges.

### Roots

**`input`** `{"input": {}}`. Type: json, optional. The document. A document of JSON `null` yields `[]`; any other JSON
value (including a string or number) is one item. Cost: the node.
`input on {"a":1} => [{"a":1}]`  `input on null => []`  `input on "s" => ["s"]`

**`current`** `{"current": {}}`. Type: json, one. The item being processed by the nearest enclosing loop body (`find`'s and
`filter`'s `where`, `maxBy`'s `key`, `list`'s `element`). Outside one it is a static error. Cost: the node.
`list(over: input, element: asString(current)) on ["a","b"] => ["a","b"]`

**`param`** `{"param": "name"}`. Type: json, one. The string the caller supplied for the declared parameter `name`.
Every declared parameter must be supplied before anything is evaluated, else `FAIL parameterMissing(name)` (the first
missing one in declaration order, before the input is read). A supplied parameter that was not declared is ignored.
Cost: the node. `param("code") with code = "A1" => ["A1"]`

**`literal`** `{"literal": v}`, `v` a string, number or boolean (not `null`, not an array or object). Type: json, one.
Numbers keep their text and follow the number rules below. Cost: the node. `literal("hi") => ["hi"]`  `literal(5) => [5]`

### Binding

**`let`** `{"let": {"name": "n", "value": E, "in": B}}`. Evaluates `E` **once**, then evaluates `B` with `ref(n)` bound
to `E`'s whole result (sequence and unusable mark). The name is 1 to 64 of `A-Za-z0-9_`. It must not be bound already
(no shadowing) and is not in scope inside `E` itself or after `B`. Nothing is re-evaluated at each `ref`, so a search done
once and read many times is paid for once. Cost: the node.
`let(m, member(input,"a"), coalesce(member(ref(m),"x"), member(ref(m),"y"))) on {"a":{"y":1}} => [1]`

**`ref`** `{"ref": "n"}`. Type of the bound value. Cost: the node.

### Navigation

**`member`** `{"member": {"of": E, "name": "k"}}`. Type: json; many if `E` is many, else optional. For each item of `E`
that is an **object**: the value of its **last** member named `k` if that value is not `null`. Items that are not objects
yield nothing. A missing member is `[]`, never a failure.
Cost: the node, plus 1 per item of `E`.
`member(input,"a") on {"a":"x"} => ["x"]`  `on {"a":null} => []`  `on {"a":1,"a":2} => [2]`  `on ["a"] => []`

**`element`** `{"element": {"of": E, "index": n}}`. `n` is an integer from 0 to `jsonNodes`. For each item that is an
**array** with more than `n` elements and whose element `n` is not `null`: that element. Objects, strings and short
arrays yield nothing. Cost: the node plus 1 per item of `E`.
`element(input,1) on ["a","b"] => ["b"]`  `on ["a"] => []`  `on {"1":"x"} => []`

**`elements`** `{"elements": {"of": E}}`. Type: json, many. For each item that is an **array**: every non-`null` element in
order. Objects are **not** iterated (use `find`). Cost: the node, plus 1 per item of `E`, plus 1 per element of each array
(including `null` ones, which are visited and skipped).
`elements(input) on ["a",null,"b"] => ["a","b"]`  `on {"a":1} => []`  `on [] => []`

### Search

**`find`** `{"find": {"in": E, "where": P, "maxDepth": d}}`. Type: json, many. `d` is an integer from 1 to 512.

**DECISION 6: `find` is a pre-order walk that includes the starting node, bounded by `maxDepth`; it visits and charges
every node, objects and arrays and scalars alike.** For each item of `E`, in order: the item is at depth 0; a node at
depth `k` has its children (array elements in order, or object members in written order, **every** member including
`null` ones and repeated names) at depth `k + 1`; nodes at depth greater than `d` are not visited. A visited **object**
for which `P` holds is yielded, **before** its descendants (so an outer match precedes an inner one, and both are
yielded). Strings are not searched: JSON text inside a string is invisible to `find` until `parseJSON` opens it.
Starting items that overlap (one inside another) yield their common matches once for each start; there is no
de-duplication. `P` is evaluated only for objects; a non-object cannot match. Cost: the node, plus **1 per node
visited** (starting nodes included, no separate per-item charge), plus the predicate's nodes for each object visited.
Alternatives considered: *post-order* (puts the inner match first, which is wrong for "the post that contains the
field"); *excluding the start node* (then `find` of the entry itself would not find the entry); *charging only matches or
only objects* (the cost would not bound the work: a million-element array would be free); *depth counted in objects only*
(arrays are real nesting in the reader's depth limit, so they count here).
```
find(input, has("tag"), 10) on {"tag":"r","kids":[{"tag":"a","sub":{"tag":"a1"}},{"tag":"b"}]}
    => [root, a, a1, b]        (as the objects, in this order)
find(...,  2) on the same     => [root, a, b]   (root 0, kids 1, a and b 2, a.sub 3 is not visited)
find(input, has("tag"), 5) on {"blob":"{\"tag\":1}"} => []   (the string is not searched)
```

### Selection

**`first`** `{"first": {"of": E}}`. Type: json, optional. The first item of `E`, if any. Evaluation is **eager**: `E` is
evaluated completely (and paid for) before `first` looks at it. Cost: the node, plus 1 if `E` is non-empty.
`first(elements(input)) on ["a","b"] => ["a"]`  `on [] => []`

**`filter`** `{"filter": {"of": E, "where": P}}`. Type: json; many if `E` is many, else optional. The items of `E` for which
`P` holds, with `current` the item. `P` is evaluated for **objects only**; a non-object is dropped. Cost: the node, plus 1
per item of `E`, plus the predicate's nodes for each object.
`filter(elements(input), has("n")) on [{"n":1},"n",{"m":2}] => [{"n":1}]`

**`maxBy`** `{"maxBy": {"of": E, "key": N}}`. Type: json, optional. For each item of `E` in order, evaluates the number
`N` with `current` the item.

**DECISION 5: `maxBy` skips items with no key, breaks ties toward the EARLIEST, yields empty for an empty or all-skipped
input; `multiply` overflow is "no number", never a trap and never a saturation.** An item whose key is absent is skipped.
Among the rest the **largest** key wins; an item replaces the current best only if its key is **strictly greater**, so
ties go to the earliest. Negative keys are ordinary. If nothing has a key the result is `[]`. Reasons: the platform
extractor this language must reproduce picks the first candidate when every size is missing or equal; skipping rather
than failing keeps an unsized version from sinking a choice among sized ones. Cost: the node, plus 1 per item, plus the
nodes of `N` evaluated for each item.
```
maxBy(elements(input), multiply(number(member(current,"w")), number(member(current,"h"))))
  on [{"id":"a","w":640,"h":480},{"id":"b","w":1280,"h":960}]   => [{"id":"b",...}]
  on [{"id":"a","w":2,"h":2},{"id":"b","w":2,"h":2}]            => [{"id":"a",...}]   (tie: earliest)
  on [{"id":"a"},{"id":"b","w":1,"h":1}]                        => [{"id":"b",...}]   (a has no key)
  on [{"id":"a"},{"id":"b"}]                                    => []
```

### Alternatives and conditions

**`coalesce`** `{"coalesce": [E1, E2, ...]}`, at least 2. Evaluates alternatives in order and returns the first that yields
at least one item; later alternatives are **not evaluated** (so a `signal` in a later alternative is reached only if
everything before it is empty). If all are empty the result is empty (unusable if any was). Alternatives are evaluated
in full, each paid for in full. Cost: the node, plus the nodes of the alternatives evaluated.
`coalesce(member(input,"a"), member(input,"b")) on {"b":1} => [1]`  `on {"a":1,"b":2} => [1]`  `on {} => []`

**`ifExists`** `{"ifExists": {"of": E, "then": T, "else": F}}`. See decision 2. Cost: the node, plus `E`, plus the chosen
branch.
`ifExists(member(input,"a"), "yes", "no") on {"a":0} => ["yes"]`  `on {"a":null} => ["no"]`  `on {} => ["no"]`

**`signal`** `{"signal": "name"}`. Type: bottom, one.

**DECISION 11: `signal` ends the whole evaluation immediately with `FAIL signal(name)`.** It is not an item and it is not
caught by `coalesce` or `ifExists`: nothing downstream is evaluated. The name must be one the **consumer** declared when it
built the ``Extractor``; the consumer maps each signal to an error of its own (sign in needed, story unavailable), so rules
cannot invent an outcome the consumer does not handle. A signal is a named *outcome of the evaluation*, not a failure to
extract, which is why it has its own case in ``ExtractionFailure``. Alternatives considered: *a record with a status
field* (every consumer would have to check it and could forget); *signals as `missing` with a conventional label* (a typo
in a label would be a silent wrong behaviour; a signal must be declared and is checked statically). Cost: the node.
`ifExists(filter(input, startsWith("path","/login")), signal("login"), E) on {"path":"/login/x"} => FAIL signal("login")`

### Strings in JSON

**`parseJSON`** `{"parseJSON": {"of": E}}`. Type: json; many if `E` is many, else optional. For each item that is a
**string**: the JSON value its text denotes, read with the bounded reader under the consumer's limits (depth, nodes,
string length) and with repeated names last-wins. Items that are not strings yield nothing.

**DECISION 7: only strings yield; malformed text is absent, and a limit overflow is the fatal `inputTooLarge`; nested
expansion and total parsed bytes are bounded by the consumer.** The text `null` parses to JSON `null`, which is absent. A
scalar document is a value (`"5"` parses to the number 5). Text that is not valid JSON is **absent**, not a failure:
platform pages embed text that sometimes is not what was expected, and an absent result lets a `coalesce` fall back or a
`required` name the thing that was missing, whereas a failure would end the evaluation with no label. But text that
**exceeds** a limit is `FAIL inputTooLarge`, because that is a resource question that a fallback must not hide. Every item
carries a *generation*: the input, a parameter and a literal are generation 0, and `parseJSON` of a string of generation
`g` yields generation `g + 1`; `member`, `elements`, `trimmed`, `stringAfterKey` and the rest inherit their source's
generation. `parseJSON` of a string whose generation is at least ``ExtractionLimits/parseExpansions`` (default 2: a document
inside a string inside a string is allowed, one more is not) is `FAIL inputTooLarge`. The total of UTF-8 bytes of all
strings parsed in one evaluation may not exceed ``ExtractionLimits/inputBytes``, else `FAIL inputTooLarge`. Alternatives
considered: *malformed text as `inputMalformed`* (kills fallbacks and loses the label); *silently truncating at a limit*
(a wrong answer that looks right). Cost: the node, plus 1 per item, plus **1 per 16 bytes parsed** (rounded up).
`member(parseJSON(member(input,"s")),"a") on {"s":"{\"a\":1}"} => [1]`  `on {"s":"{\"a\":"} => []`  `on {"s":{"a":1}} => []`

**`stringAfterKey`** `{"stringAfterKey": {"in": E, "key": "k"}}`. Type: json; many if `E` is many, else optional. `k` is 1
to 128 bytes with no `"`, `\` or control character. For each **string** item, the value of the first match of the scan
below, or nothing.

**DECISION 8: `stringAfterKey` is a linear scan over the UTF-8 bytes for `"k"`, optional white space, `:`, optional white
space, and a complete JSON string literal; the first successful candidate wins; no string context is tracked.** Precisely:
for each position `i` in the text, in increasing order, a *candidate* starts at `i` if the bytes there are `"`, then the
bytes of `k`, then `"`. From just past that closing quote: skip any run of space, tab, line feed and carriage return
(only those four); require `:`; skip the same white space again; require `"`; then read a JSON string literal in the
strict sense of RFC 8259: any scalar except `"`, `\` and control characters below U+0020, with the escapes `\" \\ \/ \b
\f \n \r \t` and `\uXXXX` (a surrogate escape only as a valid pair). If the closing `"` is reached the candidate
**succeeds** and the result is the unescaped string; the scan stops. If any step fails (no colon, the value is not a
string, a bad escape, a raw control character, a lone surrogate, the text ends) the candidate **fails** and the scan
continues from `i + 1`. If no candidate succeeds the result is nothing. The scan does **not** track whether it is inside
another string, so `"k"` found anywhere counts: `{"a":"k" : "v"}` yields `v` (the string `"k"` followed by `:` and a
string is a match). Text where `k` occurs only in escaped form (`\"k\":\"v\"`, an embedded document) has no candidate,
because the byte after `k` is `\`, not `"`. The key must match whole: `"kk"` and `"xk"` are not `"k"`. No regular
expression is used or needed: each position tries a fixed prefix and then a single forward pass, so the work is linear in the
text (a failed candidate costs at most the length of the string it started to read, and candidates start only at `"`).
Alternatives considered: *tracking string context* (a real scanner; more code on the signed path for a corner that real
scripts do not have, and the escaped-embedded case is already handled); *returning every match* (the `contextJSON` case
has one; a list invites misuse); *a regular expression* (excluded by the language's charter). Cost: the node, plus 1 per
item, plus **1 per 64 bytes of the text** (rounded up), charged before the scan.
`stringAfterKey(input,"k") on "x \"k\": \"v\"" => ["v"]`  `on "\"k\": 5, \"k\": \"ok\"" => ["ok"]`  `on "\"k\" \"v\"" => []`

**`trimmed`** `{"trimmed": {"of": E}}`. Type: json; many if `E` is many, else optional.

**DECISION 10: `trimmed` removes leading and trailing characters with the Unicode `White_Space` property, and nothing
else.** For each **string** item: the string without leading and trailing Unicode scalars whose `White_Space` property is
true (space, tab, line feed, vertical tab, form feed, carriage return, U+0085, U+00A0, U+1680, U+2000 to U+200A, U+2028,
U+2029, U+202F, U+205F, U+3000). U+200B (zero width space) and U+FEFF are **not** White_Space and stay. Interior white space is
kept. A string that is all white space becomes `""`, which is **present**; follow it with `nonEmpty` to make it absent.
Non-strings yield nothing. Alternatives: *ASCII white space only* (misses the no-break space that page text is full of);
*Foundation's `.whitespacesAndNewlines`* (a different set, tied to an OS version). Cost: the node plus 1 per item.
`trimmed(input) on "  hi \n" => ["hi"]`  `on " x " => ["x"]`  `on "​x" => ["​x"]`  `on " " => [""]`

### Predicates

A predicate is a condition on one **candidate**. Every predicate is **false** for a candidate that is not an object. A
predicate names a member of the candidate, found like `member` (the last of its name; `null` is absent); if the member is
absent the predicate is false. Each predicate node evaluated costs 1.

**`has`** `{"has": "name"}`: the member exists. `has("a") on {"a":0} => true`  `on {"a":null} => false`

**`equals`** `{"equals": {"member": "k", "to": E}}`. `E` is json, at most one item, evaluated with `current` the candidate; if it
yields nothing the predicate is false.

**DECISION 4: `equals` and `oneOf` compare without any type coercion.** Two values are equal when both are strings with the
same scalars; or both are booleans with the same value; or both are numbers that are equal as **integers** when both are
integer literals (`JSONNumber.integer` is non-nil), otherwise equal as finite `Double`s (so `2` equals `2.0` and
`1e2`; two integers are never compared through `Double`). A string never equals a number (`"1"` is not `1`), a boolean
equals nothing but a boolean, and arrays and objects equal nothing (not even themselves). Alternatives considered:
*coercing* (`"1"` equal to `1`: a platform that changes a field from number to string would then silently still
match, hiding the very change the rules are supposed to be updated for); *deep equality for arrays and objects* (no
operator needs it, and it is the expensive case).
`equals("n", 1)`: true for `{"n":1}` and `{"n":1.0}`, false for `{"n":"1"}` and `{"n":true}`. `equals("k", param("p"))` compares
the member with the parameter's string.

**`oneOf`** `{"oneOf": {"member": "k", "values": [lit, ...]}}`, 1 to 64 string, number or boolean literals: the member
equals at least one, by the rule above. `oneOf("t",[1,"a"])`: true for `{"t":"a"}`, `{"t":1}`; false for `{"t":"1"}`.

**`startsWith`** `{"startsWith": {"member": "k", "prefix": "p"}}` and **`contains`** `{"contains": {"member": "k", "text": "t"}}`.
The prefix and the text are non-empty.

**DECISION 9: `startsWith` and `contains` compare Unicode scalars exactly, with no normalisation and no case folding.** The
member must be a string. `startsWith`: its scalars begin with the prefix's. `contains`: the prefix's scalars occur
contiguously (equivalently, a byte substring of the UTF-8, which is scalar-aligned because UTF-8 is self-synchronising).
`"café"` does not contain `"é"`. Alternatives: *canonical equivalence* (Swift's default `==`; it makes two
different names compare equal in one place and not in another, and depends on the Unicode tables of the OS); *case
insensitive* (a locale question the language has no way to state). `startsWith("path","/one") on {"path":"/one/two"} => true`.

**`any`** `{"any": [P1, P2, ...]}` and **`all`** `{"all": [P1, P2, ...]}`, at least one predicate. Evaluated in order;
`any` stops at the first true and `all` at the first false, so the rest are not evaluated and cost nothing.

### Numbers

A *number* expression yields an `Int` or nothing. It is used as the `key` of `maxBy`. There is no number literal; write
`number(literal(2))`.

**`number`** `{"number": {"of": E}}`. `E` is json, at most one item. Yields the item **only if it is a JSON number literal that
``JSONNumber/integer`` accepts** (no fraction, no exponent, within `Int`); otherwise nothing. Strings are **never** parsed:
`"640"` has no number, and neither does `1080.0` or `1e3`. Cost: the node, plus `E`, plus 1 if `E` yields.
`number(member(current,"w")) on {"w":640} => 640`  `on {"w":"640"} => none`  `on {"w":640.0} => none`

**`multiply`** `{"multiply": {"a": N, "b": N}}`. Evaluates `a` then `b`. If either has no number, nothing. Otherwise the product
using overflow-reporting arithmetic; **an overflow is "no number"**. Reason: the original design had overflow as
`wrongType`, but `multiply` runs inside a `key`, where no label is in scope, so the only labelled failure it could raise
would have no label; skipping the element (as for any element with no key) is the consistent behaviour, and a saturating
product would invent an ordering the data never had. `3037000499 * 3037000499` is a number; `3037000500 * 3037000500` is none;
`4611686018427387904 * 2` is none. Cost: the node plus `a` and `b`.

**`orZero`** `{"orZero": {"of": N}}`. `N` if it has a number, else 0. It turns "no key" into a key, so an element is *ranked*
(last, among ties at 0, by document order) instead of skipped. Cost: the node plus `N`.

**`memberCount`** `{"memberCount": {"of": E}}`. `E` is json, at most one item. For an **object** the number of its members as
written: `null`-valued members and repeated names each count. For anything else, nothing. (A deduplicating count would
need a set per object; this is O(1) and equal on every input that has no repeated names, which is every input the language
was designed for.) Cost: the node, plus `E`, plus 1 if `E` yields.
`memberCount(input) on {"a":1,"b":null} => 2`  `on [1,2] => none`

### Coercions and output

These produce **output values**. Each of the three plain coercions takes a json expression of at most one item.

**DECISION 3: conversions on the wrong JSON type.** None of the coercions converts between kinds. The decision for each is
what a present-but-wrong value does:

| Coercion | Accepts | Anything else present |
|---|---|---|
| `asString` | a JSON string | empty, **unusable** |
| `asInteger` | a JSON number literal that `JSONNumber.integer` accepts | empty, **unusable** (so `1080.0`, `1e3`, `1.5`, `"1080"`, `true` and an integer past `Int` are all wrong-typed) |
| `asBoolean` | `true` or `false` | empty, **unusable** |
| `asURL` | a string that is an acceptable `https` URL (below) | `FAIL wrongType(its own label)`, immediately |

An absent operand is empty and **not** unusable. At a `required(label, ...)` an empty result is `FAIL wrongType(label)` if
unusable and `FAIL missing(label)` otherwise. Outside a `required` an unusable value is simply absent. **Principle (from the
original design): a type mismatch is a named failure only where a label is in scope; elsewhere it is an absence.** That is why
`asString(5)` is not a failure by itself (there may be a fallback) but `required("title", asString(5))` is
`wrongType("title")`. Alternatives rejected: *stringifying numbers* (`asString(5)` = `"5"`; convenient, but then a field that
turned from a string into a number is accepted silently, which is exactly the change rules exist to catch); *parsing
numeric strings* (the same); *accepting `1080.0` as an integer* (a number the platform wrote with a fraction is not an
integer field, and `JSONNumber.integer` is the one definition of "integer literal" the whole package uses).

**Why `asURL` is the exception.** A URL is the one value the app will go and *fetch*. A present value that is not an
acceptable `https` URL is a signal worth surfacing at once, and it must not be routed around by a fallback (`coalesce` of two
`asURL`s does **not** move to the second when the first is `http`): a downgrade is exactly what a fallback would otherwise
hide. An absent operand is absent (`required` then reports `missing`, with the enclosing label). The consumer **still**
checks the URL's host against its own pinned hosts; this operator checks shape only.

An acceptable URL, in full: a string of 1 to `stringBytes` bytes, every byte printable ASCII (0x21 to 0x7E, so no space and no
non-ASCII: write non-ASCII as punycode or percent-encoding); beginning with `https://` where the scheme is compared
case-insensitively; whose authority (the bytes up to the first `/`, `?` or `#`) is non-empty, does not begin with `:` and
contains no `@`; in which every `%` is followed by two hexadecimal digits; and which Foundation's `URL(string:)` accepts. The
text is kept as written. Cost for each coercion: the node, plus 1 per item.
```
required("n", asInteger(first(member(input,"n")))) on {"n":1080}   => 1080
                                                  on {"n":"1080"} => FAIL wrongType("n")
                                                  on {"n":1080.0} => FAIL wrongType("n")
                                                  on {}           => FAIL missing("n")
asURL("a", first(member(input,"u"))) on {"u":"https://h.example/x"} => url   on {"u":"http://h.example/x"} => FAIL wrongType("a")
```

**`nonEmpty`** `{"nonEmpty": {"of": E}}`: `E` is json, a string or a list, at most one item. A string, array or object with no
characters, elements or members is empty (no mark); everything else, including `0` and `false`, passes through unchanged. Cost:
the node plus 1 if `E` yields. `nonEmpty(first(member(input,"s"))) on {"s":""} => []`  `on {"s":"a"} => ["a"]`  `on {"s":0} => [0]`

**`required`**, **`optional`**: see decision 2. `required` costs the node; `optional` costs the node.

**`record`** `{"record": {"f": E, ...}}`. Field names are 1 to 64 printable ASCII characters. Each field's expression has at most
one item. Fields are evaluated in **ascending order of field name (UTF-8 bytes)**, not document order (a JSON object has no
meaningful order, and the decoded program is a dictionary), which makes failure precedence deterministic. A field whose expression is empty
is **omitted** (never `null`). Cost: the node.

**`list`** `{"list": {"over": E, "element": B}}`. See decision 2. `over` is evaluated first, then `B` for each item in order with
`current` that item. Cost: the node, plus 1 per item of `over`, plus the nodes of `B` for each item.
`list(elements(input), asString(current)) on ["a",1,"c"] => ["a","c"]`  `on [] => []`  (the integer is skipped, not a failure)

## Costs, order and limits

### The fuel cost table

**DECISION 12: the cost model.** Fuel is a count of steps, charged **before** the work it pays for; an evaluation that would
spend more than ``ExtractionLimits/fuel`` is `FAIL budgetExceeded` at the moment the charge cannot be paid, with no partial
output. A program that succeeds with fuel `F` succeeds with any larger fuel and gives the same value. Rules cannot change fuel.
**The charges below are fixed for all of 1.x**: a program that succeeds with a given fuel keeps succeeding with it, because a
1.x release may lower the cost of something but never raises it. The *limit* that these charges are spent against
(``ExtractionLimits/fuel``) is the consumer's and is provisional.

| Charge | Amount | Reason |
|---|---|---|
| each node evaluated (an expression, predicate or number node, each time it is evaluated) | 1 | the interpreter's own work per tree step; bounded by program size per evaluation |
| each item an operator consumes from its operand: `member`, `element`, `elements`, `first` (if non-empty), `filter`, `maxBy`, `list`, `parseJSON`, `stringAfterKey`, `trimmed`, `asString`, `asInteger`, `asBoolean`, `asURL`, `nonEmpty`, `number`, `memberCount` | 1 per item | work proportional to the input, so a long sequence cannot be walked for the price of one node |
| each element of each array `elements` iterates | 1 | the array is walked element by element |
| each JSON node `find` visits (starting nodes included, to `maxDepth`, objects, arrays and scalars) | 1 | the search is the one operator whose work is not the size of its output |
| `stringAfterKey` | 1 per 64 bytes of the scanned text, rounded up | the scan is linear in the text |
| `parseJSON` | 1 per 16 bytes parsed, rounded up | parsing allocates, so it is dearer per byte than scanning |
| `ifExists`, `coalesce`, `let`, `ref`, `signal`, `required`, `optional`, `record`: no item charge | node only | they consume no sequence themselves |
| a lookup of a member in an object of `m` members (`member`, and every predicate that names a member) | `m / 64` more, rounded down | a lookup is a scan, and one object can be looked up many times (DECISION 15) |
| a string compared (`equals`, `oneOf`), prefix-tested (`startsWith`), or trimmed, of `n` bytes (the shorter, for a comparison) | `n / 1024` more, rounded down | the work is proportional to the string (DECISION 15) |
| a string searched (`contains`) or checked as a URL (`asURL`) of `n` bytes | `n / 256` more, rounded down | both do more work per byte than a comparison (DECISION 15) |

**DECISION 15: large operands pay for their size.** The charges above are per item, which is exact for small items and
would let one item carry unbounded work: a 500,000-member object can be searched for a member for the price of one step, or
a 64 KiB string scanned. So an operation on an operand larger than a threshold pays the extra rows of the table, **charged
before the work**. Every operand below the thresholds (objects of fewer than 64 members, strings of fewer than 256 bytes) costs
exactly what the per-item rows say, so every case in the executable specification is unaffected. The thresholds were set from
measurement (below). Alternative rejected: *indexing every object* (a dictionary per object doubles the memory of the tree to make
a rare operation cheap).

Untaken branches, unreached alternatives and `any`/`all` operands after the one that decides cost **nothing**. The predicate
of `find` and `filter` is evaluated, and charged, only for objects.
Worked: `record(v: required("v", asString(first(member(input,"a")))))` on `{"a":"x"}` costs 6 nodes (record, required, asString,
first, member, input) + 3 items (member, first, asString) = **9**.

### Calibrating the fuel

*Measuring it yourself.* ``Extractor/measure(_:parameters:)-(Data,_)`` runs a program exactly as `run` does and reports the
fuel it spent (``ExtractionMeasurement/fuelUsed``) beside the result, with no second evaluation and no text from the
input. Run it over a representative sample of your real documents, take the largest cost, and keep a margin before
choosing ``ExtractionLimits/fuel``. The defaults below were first chosen from synthetic documents and then checked against real ones (next paragraph);
yours should come from your own.

The default ``ExtractionLimits/fuel`` is **1,500,000**, chosen from measurement so that two things hold together.

*A realistic maximal workload fits with room.* The reference program searches the whole document once with `find` (an
entry by `id` with one of three shapes), keeps the fullest with `maxBy`, maps 3,000 more items filtered to 1,000 records
with 600-byte titles and a URL each, and builds an output of about 0.65 MB. Its cost is 1,863 fuel on a document of
1,000 nodes, 92,123 on 50,000 nodes and **819,408 on 500,000 nodes** (8.36 MB, the largest the other defaults admit): 55% of
the default. The earlier default of 200,000 could not even visit every node of such a document once.

*Real pages cost far less.* The default was checked on a real device, over real page snapshots from 21 KB to 1.15 MB
(the input cap is 8 MiB): those documents cost between 305 and 114,464 fuel, against 1,500,000, and their JSON nested 21
levels deep, against a limit of 64. The default is therefore a ceiling chosen for safety, with more than an order of
magnitude of room over what was measured, not an estimate of a typical page; this is also why it stays provisional (see
"Stability" in the package README).

*The worst case at the ceiling is bounded in time.* Time per unit of fuel is about 30 to 40 ns for ordinary work in a release
build (and about 450 to 500 ns in a debug build), and the dearest single unit measured is a substring search or URL check of a
64 KiB string, about 0.5 to 0.65 microseconds. Running that until the fuel is gone (nested, so the strings are searched again
and again) took **0.89 s in a release build** at 1,500,000. A debug build is about fifty times slower on byte loops (one tenth of
the fuel took 1.3 s). Fuel stays the consumer's to set: a consumer that has measured its own inputs should set its own.

### Evaluation order and which failure wins

**DECISION 13: failure precedence is evaluation order, and evaluation order is fixed.** There is no "priority" among failures:
**the first one the evaluation reaches ends it.** The order is deterministic:

1. Before anything is evaluated, every declared parameter must be supplied: the first missing one in declaration order is
   `FAIL parameterMissing(name)`. This precedes reading the input.
2. The input is read with the bounded reader (last-wins duplicates): `FAIL inputTooLarge` or `FAIL inputMalformed`.
3. Evaluation, depth-first and left to right, in the order of each operator's operand table: `let`: `value`, then `in`;
   `member` and the other unary operators: `of`; `find`: `in`, then each node in pre-order; `filter`: `of`, then each item;
   `maxBy`: `of`, then each item's key; `ifExists`: `of`, then the chosen branch; `coalesce`: each alternative until one
   yields; `record`: fields in ascending name order; `list`: `over`, then each item's `element`; `multiply`: `a`, then `b`;
   `any`/`all`: left to right.
4. Fuel is charged as each step begins, so exhaustion beats any failure that would have come later (and loses to any that
   comes earlier).

So `required("a", ...)` in field `a` fails before `signal` in field `b` (`a` sorts first) however the JSON object was written,
and a program out of fuel before its `missing` reports `budgetExceeded`. The *static* checks (``Extractor``) have their own
fixed order: the language version and parameter names; then program size, depth and iteration nesting in one pre-order walk;
then scope and types in pre-order; then the output against the schema.

### Output limits

**DECISION 14: where the output limits are enforced.** Each is checked **as the value is built**, so the evaluation stops
at the first overflow and no partial output is returned: `FAIL budgetExceeded`.

- ``ExtractionLimits/outputRecords``: counts every element appended to **any** list in the output (one counter, shared by all
  lists). The limit is the most that may be appended; one more is `budgetExceeded`. An element that was skipped does not count.
- ``ExtractionLimits/outputBytes``: counts, over every value in the output, the UTF-8 bytes of each string and URL, **8** for
  each integer, **1** for each boolean, and the UTF-8 bytes of each record field name. Lists add nothing of their own.
  `{"v":"abcd"}` is 1 + 4 = 5. A value that would take the total past the limit is `budgetExceeded`.
- ``ExtractionLimits/stringBytes``: the longest string that may be **assembled into the output**. A string longer than it
  reaching an output field, a list element or the root is `budgetExceeded`, checked in the same place as the two limits above
  (as the value is built), however long the intermediate string it came from was allowed to be. It also bounds a program
  literal and every member name (see DECISION 17 below). The *input* string cap is a different limit,
  ``ExtractionLimits/inputStringBytes``.

Why the output is bounded at all: a rule that builds a list from every node of a hostile document could otherwise return
a megabyte per call to a consumer expecting a handful of items.

Static (program) limits, all tested at exactly the limit and one past it: ``ExtractionLimits/programNodes`` (``ExtractionRejection/tooLarge``),
``ExtractionLimits/programDepth`` (``ExtractionRejection/tooDeep``), and ``ExtractionLimits/iterationNesting``
(``ExtractionRejection/tooNested``). *Nesting* counts, along any path, the iterating operators (`elements`, `find`, `filter`,
`maxBy`, `list`) that enclose a node **through their loop body** (`where`, `key`, `element`, including every sub-expression of
those), plus the node itself if it iterates. An operand that is iterated (`of`, `in`, `over`) is outside the body: `elements`
of `elements` is nesting 1, a `find` inside a `list`'s `element` is nesting 2. Nesting is the multiplier on cost, which is why it
is bounded separately from size.

### String limits

**DECISION 17: two string limits, not one.** A real page snapshot carries input strings of megabytes (the collector allows
4 MiB for one item), yet a rule must not be able to copy a megabyte into its output or write a megabyte literal. One limit
cannot say both, and a consumer that raised it to read pages would also have loosened the literal and output caps, leaving
only ``ExtractionLimits/outputBytes``. So `stringBytes` is split:

*Parameters.* A parameter value is a string the consumer supplies, not part of the document, and the package does not bound it
on entry: bounding it would make the intermediate checks below unreachable by construction (every string an operator
produces from a bounded string is no longer than it), which would leave tested backstops as dead code. A consumer that
passes text from outside its own code (a link, say) bounds it first. An operator that consumes a parameter pays fuel in
proportion to its size (DECISION 15), and a string produced from one that exceeds `inputStringBytes` is `inputTooLarge`.

| Where a string is | Bounded by | Default | Over it |
|---|---|---|---|
| a string *value* in an input document, or in a document `parseJSON` produced | ``ExtractionLimits/inputStringBytes`` | 4 MiB | `FAIL inputTooLarge` |
| a string an operator produces on the way (the result of `stringAfterKey` or `trimmed`) | ``ExtractionLimits/inputStringBytes`` | 4 MiB | `FAIL inputTooLarge` |
| a *member name* in an input document or a `parseJSON` document | ``ExtractionLimits/stringBytes`` | 64 KiB | `FAIL inputTooLarge` |
| a string literal, a member name or any string in a *program* | ``ExtractionLimits/stringBytes`` | 64 KiB | ``ExtractionRejection/tooLarge`` |
| a string assembled into the *output* (a field, a list element, the root, a URL) | ``ExtractionLimits/stringBytes`` | 64 KiB | `FAIL budgetExceeded` |

So a program can search a 4 MiB block and parse a document out of it, but cannot emit a 4 MiB string: a result of
`stringAfterKey` of 100 KiB is a legitimate intermediate value (a `parseJSON` of it works), and `required` of it into the
output is `budgetExceeded` under the defaults. The two limits are **independent**; raising one never raises the other. The
reader clamps ``ExtractionLimits/inputStringBytes`` to ``ExtractionLimits/inputBytes`` (a string cannot be longer than the
document that holds it), and a negative value to 0; a clamped value behaves exactly as if the consumer had written the
clamped number.

The strict program reader (`Program(parsing:limits:)`) reads a *program* with `inputStringBytes` set equal to `stringBytes`
(never below the 256 bytes it keeps for operator names), so a program is never allowed megabyte strings whatever the consumer
set for pages. Recipes are read the same way, with their own 8,192-byte string bound. Alternatives considered: *one limit with
a megabyte default* (a rule could then write and emit megabyte strings, and the output cap would be `outputBytes` alone);
*bounding output strings by `outputBytes` only* (a single string could use the whole of it); *a flag on the reader* (a
consumer would have to know which of two modes it was in).

## The grammar

Every expression is a JSON object with **exactly one member, whose name is the operator**. An operator with a single
non-expression operand (a name, a literal, or a list) writes it bare; every other operator takes an object whose members are
exactly its named operands (no more, no fewer, none repeated). `input` and `current` take `{}`. An operator from another
class in a position (a predicate where an expression belongs) is ``ExtractionRejection/malformedProgram``; a name that
is in no class is ``ExtractionRejection/unknownOperation(_:)``.

**Three routes to a `Program`, one grammar.** ``Program/init(parsing:limits:)`` reads bytes strictly and is the authority (it
refuses a repeated member); the signing tool lints with it. ``Program/init(decoding:)`` builds one from a ``JSONValue`` the
caller already holds, and is the route for a rules body that carries its program as `JSONValue` and builds it inside its
validation step: a refusal then arrives as a typed ``ExtractionRejection`` the caller can report, where decoding a
`Program` field directly through `JSONDecoder` fails as an anonymous decoding error during the body's decode. The `Decodable`
conformance of `Program` is the third route, and shares the weakness of `init(decoding:)`: it cannot see a repeated member.

| Class | Operator | JSON |
|---|---|---|
| root | `input` | `{"input": {}}` |
| | `current` | `{"current": {}}` |
| | `param` | `{"param": "name"}` |
| | `literal` | `{"literal": "s" \| 5 \| true}` |
| binding | `let` | `{"let": {"name": "n", "value": E, "in": E}}` |
| | `ref` | `{"ref": "n"}` |
| navigation | `member` | `{"member": {"of": E, "name": "k"}}` |
| | `element` | `{"element": {"of": E, "index": 0}}` |
| | `elements` | `{"elements": {"of": E}}` |
| search | `find` | `{"find": {"in": E, "where": P, "maxDepth": 12}}` |
| selection | `first` | `{"first": {"of": E}}` |
| | `filter` | `{"filter": {"of": E, "where": P}}` |
| | `maxBy` | `{"maxBy": {"of": E, "key": N}}` |
| fallback | `coalesce` | `{"coalesce": [E, E, ...]}` |
| | `ifExists` | `{"ifExists": {"of": E, "then": E, "else": E}}` |
| strings | `parseJSON` | `{"parseJSON": {"of": E}}` |
| | `stringAfterKey` | `{"stringAfterKey": {"in": E, "key": "k"}}` |
| | `trimmed` | `{"trimmed": {"of": E}}` |
| outcome | `signal` | `{"signal": "name"}` |
| output | `record` | `{"record": {"field": E, ...}}` |
| | `list` | `{"list": {"over": E, "element": E}}` |
| | `required` | `{"required": {"label": "l", "of": E}}` |
| | `optional` | `{"optional": {"of": E}}` |
| | `asString`, `asInteger`, `asBoolean` | `{"asString": {"of": E}}` |
| | `asURL` | `{"asURL": {"label": "l", "of": E}}` |
| | `nonEmpty` | `{"nonEmpty": {"of": E}}` |
| predicate | `has` | `{"has": "k"}` |
| | `equals` | `{"equals": {"member": "k", "to": E}}` |
| | `oneOf` | `{"oneOf": {"member": "k", "values": [1, "a", true]}}` |
| | `startsWith` | `{"startsWith": {"member": "k", "prefix": "p"}}` |
| | `contains` | `{"contains": {"member": "k", "text": "t"}}` |
| | `any`, `all` | `{"any": [P, P, ...]}` |
| number | `number` | `{"number": {"of": E}}` |
| | `multiply` | `{"multiply": {"a": N, "b": N}}` |
| | `orZero` | `{"orZero": {"of": N}}` |
| | `memberCount` | `{"memberCount": {"of": E}}` |

A program is `{"languageVersion": 1, "parameters": ["p", ...], "output": E}`, all three members required. Parameter and
`let` names are 1 to 64 of `A-Za-z0-9_`; labels and record field names are 1 to 64 printable ASCII characters (the space
is allowed: `"image address"`). The language has **39 operators**: the 35 of the original design plus the four that its review added (`signal`,
`startsWith`, `contains`, `trimmed`), counted as 4 roots, 2 binding, 3 navigation, 1 search, 3 selection, 2 fallback and
condition, 3 strings (`parseJSON`, `stringAfterKey`, `trimmed`), 1 outcome, 4 output construction (`record`, `list`,
`required`, `optional`), 5 coercions, 7 predicates and 4 numbers.

## A worked program

The domain is a **catalogue entry**: the program reads a snapshot of a page `{"path", "blocks", "scripts"}` and produces
`{"title"?, "items": [{"kind", "url", "width", "height"}]}`. The entry is found **by property anywhere** in the JSON blocks
(each block is a string holding a JSON document) or, failing that, in a JSON document embedded as a string value inside script
text; it comes in **two spellings** of the same facts (`variants[]` with `url`, `w`, `h`, or `renditions.edges[].node` with
`src`, `width`, `height`); a carousel has `slides`, each with its own versions; and each item takes its **largest** version.
The login path ends the evaluation with the `login` signal and an absent entry with `gone`. The consumer's schema is

```
record { title: optional(string),
         items: list(record { kind: string, url: url, width: integer, height: integer }) }
```

and its signals are `login` and `gone`. The parameter `code` is the entry's id.

<!-- worked-program -->
```json
{
  "languageVersion": 1,
  "parameters": ["code"],
  "output": {
    "ifExists": {
      "of": {"filter":{"of":{"input":{}},"where":{"startsWith":{"member":"path","prefix":"/login"}}}},
      "then": {"signal":"login"},
      "else": {
        "let": {
          "name": "entry",
          "value": {
            "coalesce": [
              {
                "maxBy": {
                  "of": {
                    "find": {
                      "in": {
                        "parseJSON": {"of":{"elements":{"of":{"member":{"of":{"input":{}},"name":"blocks"}}}}}
                      },
                      "where": {
                        "all": [
                          {"equals":{"member":"id","to":{"param":"code"}}},
                          {"any":[{"has":"variants"},{"has":"renditions"},{"has":"slides"}]}
                        ]
                      },
                      "maxDepth": 12
                    }
                  },
                  "key": {"memberCount":{"of":{"current":{}}}}
                }
              },
              {
                "maxBy": {
                  "of": {
                    "find": {
                      "in": {
                        "parseJSON": {
                          "of": {
                            "stringAfterKey": {
                              "in": {"elements":{"of":{"member":{"of":{"input":{}},"name":"scripts"}}}},
                              "key": "catalogue"
                            }
                          }
                        }
                      },
                      "where": {
                        "all": [
                          {"equals":{"member":"id","to":{"param":"code"}}},
                          {"any":[{"has":"variants"},{"has":"renditions"},{"has":"slides"}]}
                        ]
                      },
                      "maxDepth": 12
                    }
                  },
                  "key": {"memberCount":{"of":{"current":{}}}}
                }
              }
            ]
          },
          "in": {
            "ifExists": {
              "of": {"ref":"entry"},
              "then": {
                "record": {
                  "title": {
                    "optional": {
                      "of": {
                        "asString": {
                          "of": {
                            "nonEmpty": {
                              "of": {
                                "first": {
                                  "of": {
                                    "member": {
                                      "of": {"member":{"of":{"ref":"entry"},"name":"title"}},
                                      "name": "text"
                                    }
                                  }
                                }
                              }
                            }
                          }
                        }
                      }
                    }
                  },
                  "items": {
                    "required": {
                      "label": "items",
                      "of": {
                        "nonEmpty": {
                          "of": {
                            "list": {
                              "over": {
                                "ifExists": {
                                  "of": {"member":{"of":{"ref":"entry"},"name":"slides"}},
                                  "then": {
                                    "elements": {"of":{"member":{"of":{"ref":"entry"},"name":"slides"}}}
                                  },
                                  "else": {"ref":"entry"}
                                }
                              },
                              "element": {
                                "let": {
                                  "name": "best",
                                  "value": {
                                    "maxBy": {
                                      "of": {
                                        "coalesce": [
                                          {
                                            "elements": {
                                              "of": {"member":{"of":{"current":{}},"name":"variants"}}
                                            }
                                          },
                                          {
                                            "member": {
                                              "of": {
                                                "elements": {
                                                  "of": {
                                                    "member": {
                                                      "of": {
                                                        "member": {"of":{"current":{}},"name":"renditions"}
                                                      },
                                                      "name": "edges"
                                                    }
                                                  }
                                                }
                                              },
                                              "name": "node"
                                            }
                                          }
                                        ]
                                      },
                                      "key": {
                                        "multiply": {
                                          "a": {
                                            "orZero": {
                                              "of": {
                                                "number": {
                                                  "of": {
                                                    "coalesce": [
                                                      {"member":{"of":{"current":{}},"name":"w"}},
                                                      {
                                                        "member": {"of":{"current":{}},"name":"width"}
                                                      }
                                                    ]
                                                  }
                                                }
                                              }
                                            }
                                          },
                                          "b": {
                                            "orZero": {
                                              "of": {
                                                "number": {
                                                  "of": {
                                                    "coalesce": [
                                                      {"member":{"of":{"current":{}},"name":"h"}},
                                                      {
                                                        "member": {"of":{"current":{}},"name":"height"}
                                                      }
                                                    ]
                                                  }
                                                }
                                              }
                                            }
                                          }
                                        }
                                      }
                                    }
                                  },
                                  "in": {
                                    "record": {
                                      "kind": {
                                        "required": {
                                          "label": "kind",
                                          "of": {
                                            "asString": {
                                              "of": {
                                                "first": {
                                                  "of": {
                                                    "ifExists": {
                                                      "of": {
                                                        "coalesce": [
                                                          {
                                                            "member": {"of":{"current":{}},"name":"clip"}
                                                          },
                                                          {
                                                            "member": {"of":{"current":{}},"name":"video"}
                                                          }
                                                        ]
                                                      },
                                                      "then": {"literal":"video"},
                                                      "else": {"literal":"image"}
                                                    }
                                                  }
                                                }
                                              }
                                            }
                                          }
                                        }
                                      },
                                      "url": {
                                        "required": {
                                          "label": "address",
                                          "of": {
                                            "asURL": {
                                              "label": "address",
                                              "of": {
                                                "first": {
                                                  "of": {
                                                    "coalesce": [
                                                      {"member":{"of":{"ref":"best"},"name":"url"}},
                                                      {"member":{"of":{"ref":"best"},"name":"src"}}
                                                    ]
                                                  }
                                                }
                                              }
                                            }
                                          }
                                        }
                                      },
                                      "width": {
                                        "required": {
                                          "label": "width",
                                          "of": {
                                            "coalesce": [
                                              {
                                                "asInteger": {
                                                  "of": {
                                                    "first": {
                                                      "of": {
                                                        "coalesce": [
                                                          {
                                                            "member": {"of":{"ref":"best"},"name":"w"}
                                                          },
                                                          {
                                                            "member": {"of":{"ref":"best"},"name":"width"}
                                                          }
                                                        ]
                                                      }
                                                    }
                                                  }
                                                }
                                              },
                                              {"asInteger":{"of":{"first":{"of":{"literal":0}}}}}
                                            ]
                                          }
                                        }
                                      },
                                      "height": {
                                        "required": {
                                          "label": "height",
                                          "of": {
                                            "coalesce": [
                                              {
                                                "asInteger": {
                                                  "of": {
                                                    "first": {
                                                      "of": {
                                                        "coalesce": [
                                                          {
                                                            "member": {"of":{"ref":"best"},"name":"h"}
                                                          },
                                                          {
                                                            "member": {"of":{"ref":"best"},"name":"height"}
                                                          }
                                                        ]
                                                      }
                                                    }
                                                  }
                                                }
                                              },
                                              {"asInteger":{"of":{"first":{"of":{"literal":0}}}}}
                                            ]
                                          }
                                        }
                                      }
                                    }
                                  }
                                }
                              }
                            }
                          }
                        }
                      }
                    }
                  }
                }
              },
              "else": {"signal":"gone"}
            }
          }
        }
      }
    }
  }
}
```

How it reads, outside in:

1. `ifExists(filter(input, startsWith(path, "/login")), signal("login"), ...)`: if the snapshot's path begins with `/login`, the
   evaluation ends with `FAIL signal("login")` (a `filter` of the one input item is the idiom for testing a condition on the
   input; `startsWith` is true for an object whose `path` member begins so).
2. `let entry = coalesce(candidates in the blocks, candidates in the scripts)`: **a document found by property anywhere in a larger
   one**. `blocks` is an array of strings, each a JSON document: `parseJSON` opens each, `find` walks each to depth 12 for
   an object whose `id` equals the parameter and which has one of the three shapes, and `maxBy memberCount` keeps the **fullest**
   (a thin object that happens to share the id loses; ties go to the earliest). The second alternative is the **JSON
   embedded as a string inside script text**: `stringAfterKey(..., "catalogue")` finds the string literal after `"catalogue":`
   in each script and unescapes it, `parseJSON` opens it. It is tried only if no block matched.
3. `ifExists(ref(entry), record, signal("gone"))`: no entry is the `gone` signal.
4. `title`: the entry's `title.text`, absent if empty. `optional(asString(nonEmpty(first(...))))`: `nonEmpty` turns `""` into absent
   before `asString`; the field is omitted, never an empty string.
5. `items`: `list` over the slides if the entry has a `slides` member (**even an empty one**: `ifExists` tests that the member
   exists), otherwise over the entry itself (`ref(entry)`). `required("items", nonEmpty(list(...)))` makes an empty list `FAIL
   missing("items")`: **an empty slides array is a missing `items`, while an absent one falls back to the entry**.
6. For each slide, `let best = maxBy(versions, area)`: **the largest-of selection**. `versions` is `coalesce` of the two spellings:
   `variants[]`, or `renditions.edges[].node`. The key reads width and height under either spelling (`w` or `width`), passing each through
   `number` (an integer literal only), `orZero` (an unsized version has area 0 instead of being skipped) and `multiply`. All areas
   equal, or none present, gives the first version.
7. Each item's fields read `best` under either spelling. `kind` is `video` if the *slide* has a `clip` or `video` member and
   `image` otherwise. `url` is `required("address", asURL("address", ...))`: absent is `FAIL missing("address")`, and `http` is
   `FAIL wrongType("address")`. `width` and `height` fall back to the literal 0 when the version has no usable integer.

Expected results, by hand (these are cases in the executable specification):

| Input (abridged) | Result |
|---|---|
| a block holding `{"id":"A1","title":{"text":"hello"},"variants":[{url a.png, w 640, h 480},{url b.png, w 1280, h 960}]}` | `{"title":"hello","items":[{"kind":"image","url":".../b.png","width":1280,"height":960}]}` |
| the same facts spelled `renditions.edges[].node` with `src`, `width`, `height`, inside a script string, after a block for another id | the largest rendition, `kind` `image` |
| `path` `/login/...` | `FAIL signal("login")` |
| no object with the id | `FAIL signal("gone")` |
| `slides: []` | `FAIL missing("items")` |
| the largest version has no address | `FAIL missing("address")` |
| the address is `http://...` | `FAIL wrongType("address")` |
| versions with no `w`/`h` | the first version, `width` 0, `height` 0 |

## Reading a page and calling an endpoint

A program never touches a page or a network. Those are the two actions with side effects, and they are **fixed code in the
consumer**; the rules supply only *parameters* to them, and the package makes those parameters unable to run code, reach
another host or exceed a bound. Both actions end the same way: **the input to every program is one JSON value**, the
*snapshot* (for a page) or the response body (for an endpoint). That uniformity is what keeps the language small.

### The snapshot

The fixed collector (``PageCollector``) reads a loaded page and returns this JSON, as a string:

```json
{
  "path": "/p/abc/",
  "blocks":  ["{\"id\":\"x1\", ...}", "{\"items\": [...]}"],
  "scripts": ["window.config = {...};"],
  "dom":     {"caption": " First line\nSecond line\n", "video": "https://cdn.example.test/v.mp4", "missing": null},
  "truncated": true
}
```

| Member | Type | Meaning |
|---|---|---|
| `path` | string | the page's `location.pathname`. |
| `blocks` | array of strings | the text content of every element matched by the recipe's `jsonBlocks` selectors, grouped by selector in the recipe's order, in document order within a selector. Each string is JSON text, for `parseJSON`. |
| `scripts` | array of strings | the raw text content of every element matched by the `scriptTexts` selectors, in the same order, for `stringAfterKey`. |
| `dom` | object | one member per read, named as the read is: a string, or `null` when there is no element, no such attribute or the value was dropped by a cap. The first match of the read's selector is the one read. **The exception is an `attributeList` read, whose member is a native JSON array of strings** (never `null`; `[]` when nothing matches).  For the property kinds `videoWidth` and `videoHeight` the string is the element's DOM **property** as decimal text, for example `"720"`: `"0"` for a `video` element whose media has not loaded, `null` for no element or an element that is not a video. A program reads the number with `parseJSON` and then `asInteger`. |
| `truncated` | `true` | present **only when a cap was hit**, and then always `true`; otherwise the member is absent. |

A program reads it with the ordinary operators: `member(input, "path")` and `startsWith` to branch on the page,
`parseJSON(elements(member(input, "blocks")))` then `find` to search the blocks, `stringAfterKey(elements(member(input,
"scripts")), "key")` for JSON assigned in script text, and `member(member(input, "dom"), "caption")` with `trimmed` for a
DOM read. The worked program above is written against exactly this shape. A rule that needs to know whether it saw the
whole page reads `has("truncated")`.

**The caps** are the collector's, fixed in its script and not settable by rules: 256 matches per selector, 4 MiB per
string and 8 MiB for the snapshot, each counted in UTF-8 bytes of the JSON text that carries the item. An item is whole or
absent: one over 4 MiB is dropped (and `truncated` is set), and the item that would take the snapshot past 8 MiB is dropped
and nothing after it is read. Because the collector never returns a partial string, the snapshot is always strict JSON that
``BoundedJSON`` reads. **The default limits read any snapshot the collector can emit, with no tuning:** the default
``ExtractionLimits/inputStringBytes`` is 4 MiB, the collector's cap for one item, and ``ExtractionLimits/inputBytes`` is 8 MiB,
the snapshot's own ceiling (DECISION 17). A rule still cannot *emit* such a string: output strings are bounded by
``ExtractionLimits/stringBytes`` (64 KiB), so a rule that wants part of a large item searches it and emits the part.

### The page recipe

A ``PageRecipe`` says what the collector should read; it is the only part of reading a page a rule supplies:

```json
{
  "jsonBlocks":  ["script[type=\"application/json\"]"],
  "scriptTexts": ["script#boot"],
  "reads": [
    {"name": "caption", "selector": ".Caption", "read": "textWithLineBreaks", "excluding": [".User", ".Comments"]},
    {"name": "video",   "selector": "video",    "read": "src",                "excluding": []}
  ]
}
```

A read is one of ten kinds:

| `read` | What it returns | `attribute` member | In `dom` |
|---|---|---|---|
| `text` | the element's text | forbidden | string or `null` |
| `textWithLineBreaks` | the text, each `<br>` read as a line feed | forbidden | string or `null` |
| `src`, `href`, `content`, `value` | that attribute of the first match | forbidden | string or `null` |
| `videoWidth`, `videoHeight` | the element's DOM **property**, as decimal text | forbidden | string or `null` |
| `attribute` | the named attribute of the **first** match | required | string or `null` |
| `attributeList` | the named attribute of **every** match, in document order, at most 256, skipping elements without it | required | **array of strings**, `[]` for no match, never `null` |

The `attribute` member of the two new kinds names one of a **closed list**: `src`, `href`, `content`, `value`,
`content-href`, `srcset`, `width`, `height`. Anything else (an event handler such as `onclick`, `style`, `srcdoc`, an
unknown name, a different case or spelling) is refused by decoding and by the validator with
``ExtractionRejection/disallowedAttribute(_:)``, and the collector script holds the same list and returns nothing for any
other name even if the validator was skipped. The value is the attribute as the page wrote it, read with `getAttribute`
(so `width` is the attribute text, such as `"100%"`, never the DOM property). A gallery's picture addresses are one list
read, and a post's full-size picture is one attribute read:

```json
{"name": "pictures", "selector": "gallery-carousel img", "read": "attributeList", "attribute": "src",          "excluding": []}
{"name": "full",     "selector": "shreddit-post",        "read": "attribute",     "attribute": "content-href", "excluding": []}
```

A program reads the first with `elements` over `member(member(input, "dom"), "pictures")`, as for any array. A recipe that
uses these kinds needs SwiftExtractionRules 1.1.0 or later: a 1.0.0 library refuses it as `malformedRecipe`, which is how
a rule store's validation hook keeps its current rules. Nothing else can be read: there is no markup,
no other attribute or property and no computed style. For the text reads, `excluding` lists descendants to remove first,
and **they are removed from a clone of the element, never from the live page**. The trim is the program's job
(`trimmed`), not the collector's. Attribute reads (all six kinds, including `attribute` and `attributeList`) and property reads cannot carry exclusions (the
validator refuses them with ``ExtractionRejection/disallowedRead(_:)``): the exclusions act on a clone's text, and an attribute is not text.

**The property reads** take the element's DOM property, not an attribute of the same name: a `video` that has an attribute
`videoWidth="999"` and no loaded media reads `"0"`. The value is decimal text (`"720"`), because every `dom` value is a
string or `null`; a program turns it into a number with `{"asInteger": {"of": {"parseJSON": {"of": E}}}}`. A `video`
whose metadata has not loaded gives `"0"`, no matching element gives `null`, and so does an element that has no such
property (a `div`). Nothing else of this kind exists (no `naturalWidth` and the like): a read is added when a real response
needs it.

#### Readiness: waiting for a page that fills itself in

A page may carry its data only after it has loaded (late hydration), and some pages never carry the data at all but are
still the answer (a login page, an embed that offers only a video). A web view reader therefore usually runs the collector
again, on the page that is already loaded, until it returns something other than `null` or a time limit passes. The
recipe's optional `ready` member says when the page is worth reading. It is a **list of conditions, any one of which
suffices**:

```json
{
  "jsonBlocks": ["script#post"],
  "scriptTexts": [],
  "reads": [],
  "ready": [
    {"pathPrefix": "/accounts/login"},
    {"selector": "script#post", "contains": "\"id\":\"{code}\""},
    {"selector": "video"}
  ]
}
```

This page is ready if its path begins with `/accounts/login`, **or** the JSON block holds the code, **or** a `video` exists.

**The polling contract: `null` means not ready.** The collector evaluates the conditions in list order and stops at the
first that holds, which makes the page ready; it then returns exactly the snapshot it would return for the recipe without
`ready`. If none holds it returns JavaScript `null`, and not a snapshot. Order never changes the outcome, only how much work
is done before it is known. A recipe without `ready` always returns a snapshot, as it always did. A condition that cannot be
evaluated (a selector the engine refuses, a placeholder with no value, a field of the wrong type from an argument that
skipped the validator) **does not hold**; it never throws, and a later condition may still hold.

A condition is one of two kinds, and **exactly one of `selector` and `pathPrefix`** is present:

- **A selector condition** holds when at least one element matched by `selector` exists (at most the first 256 matches are
  examined) and, if `contains` is present, the text content of at least one of them includes it. The test is a plain,
  case-sensitive substring test: no regular expression, no wildcard, no trimming. `contains` is allowed **only** with
  `selector`.
- **A path condition** holds when the page's `location.pathname` **begins with** `pathPrefix`. It is a plain,
  case-sensitive **prefix** test, so `/accounts/login` also matches `/accounts/login/`, `/accounts/login/next/` and
  `/accounts/loginx`, and does not match `/account`, `/Accounts/login/` or `/x/accounts/login`. It has no regular expression
  and no placeholders, and it reads **no DOM at all**: no selector is queried for it. The prefix is 1 to 128 characters,
  starts with `/`, and uses only ASCII letters, digits and `_ - . ~ /`; a control character, a brace, a space, a query or
  fragment character and anything non-ASCII are refused.

`contains` is a **template**: each `{name}` is replaced, by plain string replacement in one pass (a replaced value is not
expanded again), with the value of the parameter `name` that the consumer passed to
``PageCollector/arguments(for:parameters:)``. A placeholder that has no value means that condition does not hold, and so
does any parameter value over 256 characters (which stops every selector condition, since each may read parameters; a path
condition reads none and is unaffected). The parameters reach the script as one JSON string that it parses, never as text
of the script.

The grammar, all of it checked by ``RecipeValidator/validate(_:)`` and, for the shape, by strict decoding: `ready` is
optional (a recipe written without it decodes, and encodes as it always did; every other member stays required, and an
unknown member is refused); when present it is a list of **1 to 8** conditions (an empty list is refused: leave `ready` out
to be always ready); each condition has exactly one of `selector` and `pathPrefix`; `selector` follows the selector rules;
`contains` is optional and only with `selector`, 1 to 128 characters of printable ASCII with at most 4 `{name}`
placeholders whose names are a letter followed by up to 31 letters, digits or underscores, and no other brace. The
canonical encoding writes `ready` as an array in the given order.

**The old form is refused.** In the pre-release versions `ready` was one object. That form is refused by strict decoding with
``ExtractionRejection/obsoleteReadyForm`` (it is not quietly read as a list of one): write `"ready": [ { ... } ]`.

The conditions are tested before anything else the recipe asks for, so a page that is not ready costs one selector query per
selector condition (none for a path condition) and at most 256 substring tests each, whatever else the recipe reads, and
makes no clone and builds no snapshot.

### The fetch recipe

A ``FetchRecipe`` is a request a rule asks the consumer's fixed code to make:

```json
{
  "path": "/api/v1/items/{code}/",
  "query": [{"name": "lang", "value": "en"}, {"name": "id", "value": "{code}"}],
  "headers": [{"name": "Accept", "value": "application/json"}]
}
```

`{param}` placeholders are allowed in the path and in query *values*, never in query names or headers. They name the
program's declared parameters, and a value reaches the URL only after percent-encoding.

### What rules can and cannot do

| A rule can | A rule cannot |
|---|---|
| choose which elements of the page are read, by a selector in a small documented language | run a selector the validator has not accepted (no `:has(`, `:is(`, `:where(`, no comma lists, at most 8 combinators, 128 characters) |
| choose the text, one of four attributes, one of eight allow-listed attribute names (first match or every match) or one of two properties (`videoWidth`, `videoHeight`) to read, and what to exclude from a clone | read markup or any attribute not on the closed list (never an event handler, `style` or `srcdoc`), change the page, navigate, or make the page run anything |
| choose a path template and query on the host the consumer pinned | name a host, a scheme, userinfo or a port; add a path segment, a query or a fragment through a value; use `..` or `.` segments |
| send headers the consumer allow-listed | send `Cookie`, `Authorization`, `Host`, `Proxy-Authorization`, `Set-Cookie`, `Content-Length`, `Transfer-Encoding`, `Connection`, `Keep-Alive`, `TE`, `Trailer`, `Upgrade`, `Expect`, or any `Proxy-` or `Sec-` header, **even if the consumer lists it**; send a value with a control character or non-ASCII text |
| pass any value a program computes, as a placeholder | alter the bounds: every cap, count and length is in the consumer's code and the collector's script |

### The consumer owns the host

**DECISION 16: the host and scheme are in the consumer's code, never in the rules.** A rule set that could name a host
would turn a stolen signing key into a way to send the user's session to anywhere. So ``FetchRecipe/url(scheme:host:parameters:)``
takes the pinned scheme and host as arguments, builds the URL on them, and asserts before returning that the result's scheme and
host are exactly the pinned ones and that it carries no userinfo, port or fragment. Cookies come from the session the app already holds, and no
header a rule writes can replace them. Alternatives considered: *a host allow-list in the rules* (the rules would still choose among
hosts, and the list is one more thing to sign wrongly); *validating the template only* (a parameter value is the usual way past a
template check, so the value is encoded and the result is checked).

### Where the checks run

``RecipeValidator`` is what a consumer calls from the validation hook of its rules store, so a rule set with a bad recipe never
replaces a good one. The collector and the URL builder check again on use (``PageCollector/arguments(for:parameters:)`` validates the recipe,
and ``FetchRecipe/url(scheme:host:parameters:)`` validates the path and query), and the collector's script treats every selector as
hostile even so: a selector over 128 characters is never given to the browser's selector engine, and a selector the browser rejects is an
empty result. The recipe's text reaches the script as **one JSON string argument that the script parses**, never as source.

## The executable specification

`Tests/SwiftExtractionRulesTests/Fixtures/Semantics/*.json` holds cases in this format; the worked program is `catalogue.program`.

```
{ "format": 1, "cases": [
  { "name": "...",                         // unique across all files
    "note": "...",                         // optional: the reasoning, for a reader
    "schema": <schema>,                    // "string" | "integer" | "boolean" | "url"
                                           //   | {"optional": S} | {"list": S} | {"record": {"field": S, ...}}
    "signals": ["login"],                  // optional: the consumer's declared signals
    "limits": {"fuel": 9},                 // optional: any ExtractionLimits field, by name
    "program": <program JSON>,             // or "programText": "<raw text>" for a duplicate member
    "parameters": {"code": "A1"},
    "input": <any JSON>,                   // or "inputText": "<raw text>" for malformed or duplicate-member input
    "expected": {"value": <V>}                          // V has the shape of the schema; a url is a string;
                                                        //   an absent optional is an omitted member
              | {"failure": "missing", "label": "x"}    // an ExtractionFailure; `label` is its string
              | {"failure": "budgetExceeded"}
              | {"rejection": "tooDeep"}                // thrown by Program(parsing:) or Extractor.init
              | {"rejection": "unknownOperation", "name": "x"}
              | {"rejection": "outputDoesNotMatchSchema", "path": "items[].url"} } ] }
```

Every expected value was derived by hand from this article. The tests check that each file is well formed, that the validator
accepts every program (or rejects it exactly as the case says), that every operator, every failure and every rejection
appears in some case, that this article's worked program is the fixture's, and that the evaluator produces every `value` and
`failure` exactly, with the exact fuel where a case states it.

## Topics

### The language

- ``Program``
- ``ExtractionExpression``
- ``ExtractionPredicate``
- ``ExtractionNumber``
- ``Literal``

### Types and outcomes

- ``Schema``
- ``ExtractedValue``
- ``ExtractionFailure``
- ``ExtractionRejection``

### Checking a program

- ``Extractor``
- ``GoldenCase``
- ``ExtractionLimits``

### Reading a page and calling an endpoint

- ``PageRecipe``
- ``DOMRead``
- ``ReadyCondition``
- ``FetchRecipe``
- ``RecipeValidator``
- ``PageCollector``
