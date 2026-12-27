# Design Verification Regression Framework

[![Regression](https://github.com/sinjinigupta01/dv-regression-framework/actions/workflows/regression.yml/badge.svg)](https://github.com/sinjinigupta01/dv-regression-framework/actions/workflows/regression.yml)

One command runs seeded regressions on three designs (SPI, AXI4-Lite and a packet router), decides pass or fail from evidence rather than exit codes, groups failures by cause, merges functional coverage and picks the smallest set of runs that keeps it. It uses open-source simulators only.

```mermaid
flowchart LR
  A[Suites<br/>SPI, AXI4-Lite, router] --> B[Build each<br/>simulator once]
  B --> C[Parallel seeded runs<br/>in isolated folders]
  C --> D[Perl log parser]
  C --> E[Covergroup reader]
  D --> F[Verdict and<br/>failure groups]
  E --> G[Merged coverage<br/>and seed ranking]
  F --> H[HTML dashboard, JUnit,<br/>JSON, CSV]
  G --> H
  H --> I[Replay and<br/>baseline compare]
```

## Designs under regression

| Suite | Design | Bench | Simulator |
|---|---|---|---|
| `spi` | SPI master and slave, 4 modes, 17 legal configurations | Native self-checking with per-clock reference models, plus 8 runs that must fail | Icarus Verilog |
| `spi_uvm` | SPI master and slave in loopback, unrelated clocks | Layered UVM: agent, separate wire and host monitors, three-stream scoreboard; plus 2 fault tests that must fail | Verilator |
| `axi4lite` | AXI4-Lite register slave | UVM: directed, constrained random, and overlapping reads and writes with resets; plus 1 fault test that must fail | Verilator |
| `router` | 4-port AXI4-Stream packet router, two architectures | UVM with bound SVA checkers | Verilator |

The sources are copies from [SPI-Master-RTL-to-STA](https://github.com/sinjinigupta01/SPI-Master-RTL-to-STA), [AXI4-Lite-UVM-Verification](https://github.com/sinjinigupta01/AXI4-Lite-UVM-Verification) and [axis-qos-router](https://github.com/sinjinigupta01/axis-qos-router), so this repository runs on its own.

## Results

Latest CI regression with two seeds: 119 runs, 108 pass and 11 fail on purpose as required. All planned functional bins are covered.

| Suite | Passing runs | Covered bins | Smallest run set with the same coverage |
|---|---:|---:|---:|
| `spi` | 51 | 18/18 | 1 |
| `spi_uvm` | 2 | 44/44 | 1 |
| `axi4lite` | 7 | 43/43 | 1 |
| `router` | 48 | 179/179 | 2 (12 s of simulation instead of 152 s) |

## Run it

Linux or WSL Ubuntu with g++ 11 or newer, make, git, perl, python3-venv and iverilog:

```bash
source setup.sh
python3 -m regress run --suite spi spi_uvm axi4lite router --seeds 1 2 3 --out build/run1
```

Open `build/run1/dashboard.html`. For a first try, `--suite spi` needs no UVM build and finishes in seconds.

```bash
python3 -m regress rank build/run1/summary.json                              # smallest run set with the same coverage
python3 -m regress replay build/run1/summary.json --id voq_reset_test__seed_2 --out build/replay
python3 -m regress compare build/run1/summary.json build/run2/summary.json   # new failures, lost coverage
python3 scripts/fault_demo.py                                                # plant one bug per design
python3 -m unittest discover -s tests                                        # tests of the framework itself
```

## When does a run count as passed?

A clean exit code is not enough. All of these must hold:

- The log contains a complete UVM summary, or the native bench's final line.
- SPI and AXI4-Lite runs report exactly the planned number of checked transfers.
- The summary agrees with the errors actually printed.
- UVM and seeded runs echo the requested seed, and the stimulus trace is present.
- Required coverage bins were hit.

A truncated log, a simulator crash, a timeout, a wrong seed or a summary that contradicts its own messages is reported as a failure. Negative tests must fail for the stated reason: any other error in the same run makes them red.

## Bug audit: are the tests strong enough?

Coverage shows what was exercised, not whether a mistake would be noticed. `scripts/bug_audit.py` plants every simple RTL bug, one at a time: a wrong operator, a missing reset, a forgotten condition. All versions are compiled into one simulator, and each is run against the tests.

| Target | Bugs planted | Caught | No visible effect | Missed |
|---|---:|---:|---:|---:|
| SPI reset synchronizer | 12 | 12 | 0 | 0 |
| SPI master | 215 | 196 | 19 | 0 |
| SPI slave | 123 | 110 | 13 | 0 |
| AXI4-Lite registers | 134 | 125 | 9 | 0 |
| AXI4-Lite peripheral | 199 | 188 | 11 | 0 |
| AXI4-Lite to SPI wrapper | 142 | 141 | 1 | 0 |
| Router, virtual output queues | 407 | 353 | 54 | 0 |
| Router, single-queue ingress | 219 | 204 | 15 | 0 |
| Total | 1,451 | 1,329 | 122 | 0 |

A change without visible effect is, for example, a different reset value in a register that is always loaded before it is read. Each of the 122 has a written reason in [audit/accepted.json](audit/accepted.json), and CI fails if any other bug slips through.

The first run missed real bugs in all three designs' benches. No bug was found in the RTL itself. The [error log](docs/error_log.md) explains the holes in the tools, and links to the logs of the designs.

```bash
python3 scripts/bug_audit.py --target spi_slave --out build/audit1          # minutes; the router takes much longer
```

What this does not show: only single, simple changes are planted. A missing feature or a misunderstood specification needs a review, not an audit. For 88 of the 122 a SAT solver also found no difference, within 9 to 40 clocks at small parameters. For the other 34, all in the virtual-output-queue ingress, the solver ran out of time, so they rest on the written reason alone.

## Does it catch real bugs?

`scripts/fault_demo.py` plants one RTL bug per design in a temporary copy and requires the regression to fail with the expected symptom.

| Design | Planted bug | Result |
|---|---|---|
| SPI | Receive shift register fills from the wrong end | detected, 6 of 6 runs fail |
| AXI4-Lite | Byte strobes ignored | detected, 2 of 2 runs fail |
| Router | Buffer slots of a dropped packet never freed | detected, 4 of 6 runs fail |

In the router case the smoke test still passes, because it never drops a packet. The leak assertion fires in the error and overload tests.

## Replay

Each run records a SHA-256 hash of its ordered stimulus. `replay` repeats a run from the saved report and compares hash, verdict, diagnostics and coverage. A replay that produces different stimulus fails, even if it passes its checks.

## Adding a design

Create `suites/<name>.py` with a `cases(seeds)` function and, for a shared simulator, a `BUILDS` dictionary; then add the name to `SUITES` in `regress/runner.py`. `suites/axi4lite.py` is the shortest example. A JSON manifest works as well: `python3 -m regress run --manifest my_cases.json --out build/x`.

## Limits

- Coverage merging reads Verilator covergroup data. Other simulators can print `COVERAGE: bin=<name> hits=<n>` lines.
- Ranking looks at functional bins only. Keep more seeds than the ranked minimum: coverage does not measure bug-finding power.
- Failure categories come from message patterns. They sort the queue; they are not a root-cause analysis.
