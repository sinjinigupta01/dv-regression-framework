#!/usr/bin/env bash
# Run once:  source setup.sh     (Linux or WSL Ubuntu; needs g++ 11+, make, git, perl, python3-venv, iverilog)
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -d "$_here/.venv" ] || python3 -m venv "$_here/.venv"
. "$_here/.venv/bin/activate"
pip install -q verilator==5.54.0 z3-solver==5.5.0.0
export PATH="$(python3 -c 'import os, verilator; print(os.path.join(os.path.dirname(verilator.__file__), "bin"))'):$PATH"
if [ ! -d "$_here/third_party/uvm" ]; then
  git clone -q https://github.com/chipsalliance/uvm-verilator.git "$_here/third_party/uvm"
  git -C "$_here/third_party/uvm" checkout -q 5d72b6618acfddece7f09382a032ccbc05862fdc
fi
verilator --version
