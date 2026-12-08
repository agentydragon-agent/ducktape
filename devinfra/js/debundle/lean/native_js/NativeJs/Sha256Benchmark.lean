import Hash.Sha256.Fast
import Hash.Sha256.Hex
import NativeJs.Sha256Fast

namespace NativeJs.Sha256Benchmark

private def repeatString (unit : String) (count : Nat) : String := Id.run do
  let mut result := ""
  let mut fragment := unit
  let mut remaining := count
  while remaining > 0 do
    if remaining % 2 == 1 then result := result ++ fragment
    remaining := remaining / 2
    if remaining > 0 then fragment := fragment ++ fragment
  return result

@[noinline] private def baselineBytes (bytes : ByteArray) : ByteArray :=
  Hash.Sha256.Fast.sha256 bytes

@[noinline] private def baselineSource (source : String) : ByteArray :=
  Hash.Sha256.Fast.sha256 source.toUTF8

@[noinline] private def candidateBytes (bytes : ByteArray) : ByteArray :=
  NativeJs.Sha256Fast.sha256 bytes

@[noinline] private def candidateSource (source : String) : ByteArray :=
  NativeJs.Sha256Fast.sha256 source.toUTF8

private def measure {α : Type} (mib sample : Nat) (implementation path : String)
    (expected : String) (hash : α → ByteArray) (input : α) : IO (Nat × String) := do
  let start ← IO.monoMsNow
  let digest := hash input
  let hex := Hash.Sha256.Hex.encode digest
  unless hex == expected do
    throw (IO.userError s!"{implementation}/{path} SHA-256 mismatched the known digest for {mib} MiB")
  let finish ← IO.monoMsNow
  let elapsed := finish - start
  IO.println s!"SHA256_BENCH mib={mib} sample={sample} implementation={implementation} path={path} elapsed_ms={elapsed} sha256={hex}"
  return (elapsed, hex)

private def checkSame (what : String) (left right : String) : IO Unit := do
  unless left == right do
    throw (IO.userError s!"SHA-256 paths disagreed for {what}")

private def benchmark (mib : Nat) (expected : String) : IO Unit := do
  let unit := "export const π = \"café-λ-🙂\";\n"
  let unitBytes := unit.toUTF8.size
  let source := repeatString unit (mib * 1024 * 1024 / unitBytes)
  let bytes := source.toUTF8
  for sample in [0:3] do
    let mut baselineByteHex := ""
    let mut candidateByteHex := ""
    let mut baselineSourceHex := ""
    let mut candidateSourceHex := ""
    if sample % 2 == 0 then
      let (_, hex) ← measure mib sample "baseline" "bytes" expected baselineBytes bytes
      baselineByteHex := hex
      let (_, hex) ← measure mib sample "candidate" "bytes" expected candidateBytes bytes
      candidateByteHex := hex
      let (_, hex) ← measure mib sample "candidate" "source" expected candidateSource source
      candidateSourceHex := hex
      let (_, hex) ← measure mib sample "baseline" "source" expected baselineSource source
      baselineSourceHex := hex
    else
      let (_, hex) ← measure mib sample "candidate" "source" expected candidateSource source
      candidateSourceHex := hex
      let (_, hex) ← measure mib sample "baseline" "source" expected baselineSource source
      baselineSourceHex := hex
      let (_, hex) ← measure mib sample "baseline" "bytes" expected baselineBytes bytes
      baselineByteHex := hex
      let (_, hex) ← measure mib sample "candidate" "bytes" expected candidateBytes bytes
      candidateByteHex := hex
    checkSame s!"{mib} MiB bytes" baselineByteHex candidateByteHex
    checkSame s!"{mib} MiB source" baselineSourceHex candidateSourceHex

def main : IO Unit := do
  benchmark 5 "5e5c2d7fa446bfb17c53629ca07f5fa2738bbb9c4885e420364bd0190cda6535"
  benchmark 10 "f7fb09e57f9ddfacd5d60d2c3d9aa9ad17db186c09ff8be3a10bf64e22d8446f"
  benchmark 15 "c93160135b3681826595c7320960e9f83a5dfce9929736add9c833e0e695f970"

end NativeJs.Sha256Benchmark

def main : IO Unit := NativeJs.Sha256Benchmark.main
