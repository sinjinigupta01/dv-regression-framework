# Error log

Every real error found in this framework and in the bug audit: what the code is for, what went wrong, what it broke, why it happened and how it was fixed. Errors in the designs and their benches are logged in their own repositories: [SPI](https://github.com/sinjinigupta01/SPI-Master-RTL-to-STA/blob/main/docs/error_log.md), [AXI4-Lite](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification/blob/main/docs/error-log.md), [router](https://github.com/sinjinigupta01/axis-qos-router/blob/main/docs/error_log.md).

## 1. The AXI4-Lite bench was an old copy

- **Purpose of the code:** `designs/` holds copies of three designs and their benches, so this repository runs on its own.
- **Error:** the AXI4-Lite copy was older than the concurrent read and write test in its home repository.
- **What broke:** nothing visible. The suite passed with full coverage of its own bins, but its tests catch only 98 of 134 planted bugs. The current bench catches 125, and the other 9 have no visible effect.
- **Why it happened:** the copy was made by hand, and a passing suite gave no reason to look again.
- **Fix:** the copy is current, with three more tests in the suite. The bug audit runs in CI, so a weaker bench turns it red.

## 2. An audit that planted nothing looked like a perfect result

- **Purpose of the code:** before the run, `scripts/bug_audit.py` drops planted bugs that do not compile.
- **Error:** in the first version the check itself failed for some designs: one tool did not know a legal construct, another stopped at a harmless warning. Every bug was dropped.
- **What broke:** the report said "0 bugs, 0 missed" for the AXI4-Lite registers and the SPI wrapper.
- **What did not break:** the design with all bugs built in still compiled and passed, so there was no error message.
- **Why it happened:** "nothing missed" was the only thing the report looked at, not how many bugs there were.
- **Fix:** warnings no longer count as errors, and the audit stops if a file has no planted bug left.

## 3. Bugs were planted in code that was not compiled

- **Purpose of the code:** the AXI4-Lite peripheral has lines for the SPI wrapper between `` `ifdef AXI_SPI `` and `` `endif ``.
- **Error:** the audit of the peripheral on its own also changed those lines.
- **What broke:** six bugs were reported as missed, although no test could have seen them. One looked alarming: an error response turned into OKAY.
- **Why it happened:** the planting tool reads text and does not know which lines the compiler keeps.
- **Fix:** the tool plants bugs in those lines only when the wrapper is built. There, all but one are caught, and the last one has no visible effect.

## 4. The solver compared data that means nothing

- **Purpose of the code:** `regress/equiv.py` searches for an input that tells a missed bug from the original design.
- **Error:** for the router it also compared data pins while their valid signal was low.
- **What broke:** it answered "outputs differ" even when a constant was replaced by the same value.
- **Why it happened:** the method worked for SPI and AXI4-Lite, where every output has a defined value after reset, and was reused without a test on two identical designs.
- **Fix:** data is compared only while it is valid, and identical designs were compared first as a control.

## 5. A bug caught by a lucky seed

- **Purpose of the code:** the audit reports for each planted bug whether any test failed.
- **Error:** two SPI bugs were caught only because a random reset happened to hit the right clock.
- **What broke:** they were missed as soon as the random seed changed.
- **Why it happened:** "caught once" was read as "will be caught".
- **Fix:** a test that resets the design at every clock of a frame. The same lesson applies to any bug that a single random test catches.
