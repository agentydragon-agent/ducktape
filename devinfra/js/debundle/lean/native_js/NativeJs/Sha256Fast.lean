/-!
An imperative native SHA-256 implementation for large source digests.

The pinned `Hash.Sha256.Fast` implementation is the correctness oracle. This
module keeps the same FIPS 180-4 compression function, but uses mutable arrays
and scalar round state so the native compiler does not allocate vectors for
each schedule and round.
-/

namespace NativeJs.Sha256Fast

private abbrev Word := UInt32

private def roundConstants : Array Word :=
  #[0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]

private def initialState : Array Word :=
  #[0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]

private def rotateRight (x : Word) (n : Nat) : Word :=
  (x >>> n.toUInt32) ||| (x <<< (32 - n).toUInt32)

private def byteAt (bytes : ByteArray) (i : Nat) : UInt8 :=
  if h : i < bytes.size then bytes[i] else 0

private def wordAt (bytes : ByteArray) (offset i : Nat) : Word :=
  ((byteAt bytes (offset + 4 * i)).toUInt32 <<< 24) |||
    (((byteAt bytes (offset + 4 * i + 1)).toUInt32 <<< 16) |||
      (((byteAt bytes (offset + 4 * i + 2)).toUInt32 <<< 8) |||
        (byteAt bytes (offset + 4 * i + 3)).toUInt32))

private def messageSchedule (bytes : ByteArray) (offset : Nat) : Array Word := Id.run do
  let mut schedule := Array.replicate 64 (0 : Word)
  for i in [0:16] do
    schedule := schedule.set! i (wordAt bytes offset i)
  for i in [16:64] do
    let x15 := schedule[i - 15]!
    let x2 := schedule[i - 2]!
    let s0 := rotateRight x15 7 ^^^ rotateRight x15 18 ^^^ (x15 >>> 3)
    let s1 := rotateRight x2 17 ^^^ rotateRight x2 19 ^^^ (x2 >>> 10)
    schedule := schedule.set! i (s1 + schedule[i - 7]! + s0 + schedule[i - 16]!)
  return schedule

private def compress (state : Array Word) (schedule : Array Word) : Array Word := Id.run do
  let mut a := state[0]!
  let mut b := state[1]!
  let mut c := state[2]!
  let mut d := state[3]!
  let mut e := state[4]!
  let mut f := state[5]!
  let mut g := state[6]!
  let mut h := state[7]!
  for i in [0:64] do
    let big1 := rotateRight e 6 ^^^ rotateRight e 11 ^^^ rotateRight e 25
    let choose := (e &&& f) ^^^ (~~~e &&& g)
    let t1 := h + big1 + choose + roundConstants[i]! + schedule[i]!
    let big0 := rotateRight a 2 ^^^ rotateRight a 13 ^^^ rotateRight a 22
    let majority := (a &&& b) ^^^ (a &&& c) ^^^ (b &&& c)
    let t2 := big0 + majority
    let nextA := t1 + t2
    h := g
    g := f
    f := e
    e := d + t1
    d := c
    c := b
    b := a
    a := nextA
  return #[state[0]! + a, state[1]! + b, state[2]! + c, state[3]! + d,
    state[4]! + e, state[5]! + f, state[6]! + g, state[7]! + h]

private def lengthBytes (bitLength : Nat) : List UInt8 :=
  [UInt8.ofNat (bitLength >>> 56), UInt8.ofNat (bitLength >>> 48),
   UInt8.ofNat (bitLength >>> 40), UInt8.ofNat (bitLength >>> 32),
   UInt8.ofNat (bitLength >>> 24), UInt8.ofNat (bitLength >>> 16),
   UInt8.ofNat (bitLength >>> 8), UInt8.ofNat bitLength]

private def padSuffix (length : Nat) : ByteArray :=
  ((0x80 :: List.replicate ((119 - length % 64) % 64) (0 : UInt8)) ++
    lengthBytes (8 * length)).toByteArray

private def wordBytes (word : Word) : Array UInt8 :=
  #[UInt8.ofNat (word >>> 24).toNat, UInt8.ofNat (word >>> 16).toNat,
    UInt8.ofNat (word >>> 8).toNat, UInt8.ofNat word.toNat]

/-- SHA-256 over bytes, with the FIPS 180-4 byte-oriented padding rule. -/
def sha256 (message : ByteArray) : ByteArray := Id.run do
  let padded := message ++ padSuffix message.size
  let mut state := initialState
  let mut offset := 0
  while offset < padded.size do
    state := compress state (messageSchedule padded offset)
    offset := offset + 64
  let mut digest := ByteArray.emptyWithCapacity 32
  for word in state do
    for byte in wordBytes word do
      digest := digest.push byte
  return digest

end NativeJs.Sha256Fast
