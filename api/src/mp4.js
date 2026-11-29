// Reads the duration of an MP4/M4A file (what iOS AVAudioRecorder writes)
// from its `moov/mvhd` box, so long audio is rejected before paying OpenRouter.

function findBox(buf, start, end, type) {
  let offset = start
  while (offset + 8 <= end) {
    let size = buf.readUInt32BE(offset)
    let header = 8
    if (size === 1) {
      size = Number(buf.readBigUInt64BE(offset + 8))
      header = 16
    } else if (size === 0) {
      size = end - offset
    }
    if (size < header || offset + size > end) return null
    if (buf.toString('latin1', offset + 4, offset + 8) === type) {
      return [offset + header, offset + size]
    }
    offset += size
  }
  return null
}

/** Duration in seconds, or null when the buffer is not a readable MP4. */
export function mp4DurationSeconds(buf) {
  try {
    const moov = findBox(buf, 0, buf.length, 'moov')
    const mvhd = moov && findBox(buf, moov[0], moov[1], 'mvhd')
    if (!mvhd) return null
    const [s] = mvhd
    const v1 = buf[s] === 1
    const timescale = buf.readUInt32BE(s + (v1 ? 20 : 12))
    const duration = v1 ? Number(buf.readBigUInt64BE(s + 24)) : buf.readUInt32BE(s + 16)
    return timescale > 0 && duration > 0 ? duration / timescale : null
  } catch {
    return null
  }
}
