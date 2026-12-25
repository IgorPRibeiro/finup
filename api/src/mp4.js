// Reads the duration of an MP4/M4A file, so long audio is rejected before paying
// OpenRouter: `moov/mvhd` for what iOS writes, the fragments for browsers.

/** All sibling boxes; `exact` is false when bytes are left over or a size is wrong. */
function children(buf, [start, end]) {
  const boxes = []
  let offset = start
  while (offset + 8 <= end) {
    let size = buf.readUInt32BE(offset)
    let header = 8
    if (size === 1 && offset + 16 <= end) {
      size = Number(buf.readBigUInt64BE(offset + 8))
      header = 16
    } else if (size === 0) {
      size = end - offset
    }
    if (size < header || offset + size > end) break
    boxes.push({ type: buf.toString('latin1', offset + 4, offset + 8), body: [offset + header, offset + size] })
    offset += size
  }
  return { boxes, exact: offset === end }
}

const all = (buf, range, type) => children(buf, range).boxes.filter((b) => b.type === type).map((b) => b.body)
const one = (buf, range, type) => range && all(buf, range, type)[0]

/** Reads inside a box only: past its end the bytes belong to something else. */
function u32(buf, [start, end], at) {
  if (start + at + 4 > end) throw new Error('short box')
  return buf.readUInt32BE(start + at)
}
// Version 1 boxes use 64-bit times, which shifts the fields after them.
const versioned = (buf, box, v0, v1) => u32(buf, box, buf[box[0]] === 1 ? v1 : v0)

/**
 * Seconds of audio in the `moof` fragments (what MediaRecorder writes, leaving
 * `mvhd` at zero). Throws or returns null when any part cannot be measured.
 */
function fragmentSeconds(buf, moov, moofs) {
  const tracks = new Map()
  for (const trak of all(buf, moov, 'trak')) {
    const id = versioned(buf, one(buf, trak, 'tkhd'), 12, 20)
    const timescale = versioned(buf, one(buf, one(buf, trak, 'mdia'), 'mdhd'), 12, 20)
    if (timescale) tracks.set(id, { timescale, standard: 0, total: 0, first: null, last: 0 })
  }
  const mvex = one(buf, moov, 'mvex')
  for (const trex of mvex ? all(buf, mvex, 'trex') : []) {
    const track = tracks.get(u32(buf, trex, 4))
    if (track) track.standard = u32(buf, trex, 12)
  }

  for (const moof of moofs) {
    for (const traf of all(buf, moof, 'traf')) {
      const tfhd = one(buf, traf, 'tfhd')
      const flags = u32(buf, tfhd, 0) & 0xffffff
      const track = tracks.get(u32(buf, tfhd, 4))
      if (!track) return null
      const standard = flags & 0x8
        ? u32(buf, tfhd, 8 + (flags & 0x1 ? 8 : 0) + (flags & 0x2 ? 4 : 0))
        : track.standard

      let length = 0
      for (const trun of all(buf, traf, 'trun')) {
        const f = u32(buf, trun, 0) & 0xffffff
        const count = u32(buf, trun, 4)
        if (!(f & 0x100)) {
          if (count && !standard) return null
          length += count * standard
          continue
        }
        const stride = 4 * [0x100, 0x200, 0x400, 0x800].filter((bit) => f & bit).length
        const first = 8 + (f & 0x1 ? 4 : 0) + (f & 0x4 ? 4 : 0)
        for (let i = 0; i < count; i++) length += u32(buf, trun, first + i * stride)
      }

      const tfdt = one(buf, traf, 'tfdt')
      if (tfdt) {
        const base = buf[tfdt[0]] === 1
          ? u32(buf, tfdt, 4) * 2 ** 32 + u32(buf, tfdt, 8)
          : u32(buf, tfdt, 4)
        track.first = Math.min(track.first ?? base, base)
        track.last = Math.max(track.last, base + length)
      }
      track.total += length
    }
  }
  // The longer of "sum of samples" and "span of timestamps", so gaps count too.
  return Math.max(0, ...[...tracks.values()].map((t) => Math.max(t.total, t.last - (t.first ?? 0)) / t.timescale))
}

/** Duration in seconds, or null when the buffer is not a readable MP4. */
export function mp4DurationSeconds(buf) {
  try {
    const top = children(buf, [0, buf.length])
    const moov = top.boxes.find((b) => b.type === 'moov')?.body
    const mvhd = one(buf, moov, 'mvhd')
    if (!mvhd) return null
    const v1 = buf[mvhd[0]] === 1
    const timescale = versioned(buf, mvhd, 12, 20)
    const duration = v1 ? Number(buf.readBigUInt64BE(mvhd[0] + 24)) : u32(buf, mvhd, 16)
    const header = timescale > 0 && duration > 0 ? duration / timescale : 0

    const moofs = top.boxes.filter((b) => b.type === 'moof').map((b) => b.body)
    if (!moofs.length && !one(buf, moov, 'mvex')) return header || null

    // Fragmented: every byte must be accounted for, or audio could hide in the rest.
    if (!top.exact || !moofs.length) return null
    const fragments = fragmentSeconds(buf, moov, moofs)
    if (!fragments) return null
    const unknown = duration === (v1 ? 2 ** 64 : 0xffffffff) // all ones
    return Math.max(fragments, unknown ? 0 : header)
  } catch {
    return null
  }
}
