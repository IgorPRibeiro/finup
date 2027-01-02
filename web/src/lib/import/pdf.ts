// PDF → glifos pelo pdf.js, no navegador: o arquivo não sai da máquina.
import { ImportError, type ParsedStatement } from './common.ts'
import { parseItau, type Glyph } from './itau.ts'

type PDFJS = typeof import('pdfjs-dist')
/** Matriz do PDF: [a b c d e f]. */
type Matrix = number[]
type TextGlyph = { unicode: string; width: number; isSpace: boolean }

const IDENTITY: Matrix = [1, 0, 0, 1, 0, 0]
const multiply = (a: Matrix, b: Matrix): Matrix => [
  a[0]! * b[0]! + a[1]! * b[2]!, a[0]! * b[1]! + a[1]! * b[3]!,
  a[2]! * b[0]! + a[3]! * b[2]!, a[2]! * b[1]! + a[3]! * b[3]!,
  a[4]! * b[0]! + a[5]! * b[2]! + b[4]!, a[4]! * b[1]! + a[5]! * b[3]! + b[5]!,
]
const shift = (x: number, y: number, matrix: Matrix) => multiply([1, 0, 0, 1, x, y], matrix)

/** Refaz as posições do texto a partir dos operadores: `getTextContent` junta pedaços e perde os vãos. */
function pageGlyphs(OPS: PDFJS['OPS'], fns: number[], args: any[]): Glyph[] {
  const glyphs: Glyph[] = []
  // Estado gráfico, salvo e restaurado junto.
  let g = { ctm: IDENTITY, font: 0, charSpacing: 0, wordSpacing: 0, scale: 1, leading: 0 }
  const stack: (typeof g)[] = []
  let text = IDENTITY
  let line = IDENTITY
  const move = (x: number, y: number) => void (text = line = shift(x, y, line))
  fns.forEach((fn, i) => {
    const a = args[i]
    if (fn === OPS.save) stack.push({ ...g })
    else if (fn === OPS.restore) g = stack.pop() ?? g
    else if (fn === OPS.transform) g.ctm = multiply(a, g.ctm)
    else if (fn === OPS.beginText) text = line = IDENTITY
    else if (fn === OPS.setFont) g.font = a[1]
    else if (fn === OPS.setCharSpacing) g.charSpacing = a[0]
    else if (fn === OPS.setWordSpacing) g.wordSpacing = a[0]
    else if (fn === OPS.setHScale) g.scale = a[0] / 100
    else if (fn === OPS.setLeading) g.leading = -a[0]
    else if (fn === OPS.setTextMatrix) text = line = Array.from<number>(a[0]?.length ? a[0] : a)
    else if (fn === OPS.moveText) move(a[0], a[1])
    else if (fn === OPS.setLeadingMoveText) {
      g.leading = a[1]
      move(a[0], a[1])
    } else if (fn === OPS.nextLine) move(0, g.leading)
    else if (fn === OPS.showText) {
      for (const item of a[0] as (TextGlyph | number)[]) {
        if (typeof item === 'number') {
          text = shift(-item / 1000 * g.font * g.scale, 0, text)
          continue
        }
        const width = item.width / 1000 * g.font * g.scale
        const at = multiply(text, g.ctm)
        glyphs.push({ char: item.unicode, x: at[4]!, end: shift(width, 0, at)[4]!, y: at[5]!, size: Math.hypot(at[2]!, at[3]!) * g.font })
        text = shift(width + (g.charSpacing + (item.isSpace ? g.wordSpacing : 0)) * g.scale, 0, text)
      }
    }
  })
  return glyphs
}

export async function glyphsOf(pdfjs: PDFJS, data: Uint8Array): Promise<Glyph[][]> {
  // Cópia: o pdf.js transfere o buffer para o worker.
  const task = pdfjs.getDocument({ data: new Uint8Array(data), disableFontFace: true, useWasm: false, verbosity: 0 })
  try {
    const doc = await task.promise
    const pages: Glyph[][] = []
    for (let n = 1; n <= doc.numPages; n++) {
      const list = await (await doc.getPage(n)).getOperatorList()
      pages.push(pageGlyphs(pdfjs.OPS, list.fnArray, list.argsArray))
    }
    return pages
  } catch (error) {
    const name = (error as Error | undefined)?.name
    if (name === 'PasswordException') throw new ImportError('protectedPDF')
    if (name === 'InvalidPDFException' || name === 'FormatError') throw new ImportError('binaryFile')
    throw error
  } finally {
    await task.destroy()
  }
}

export async function parsePDF(data: Uint8Array, today: string): Promise<ParsedStatement> {
  // Só baixa o pdf.js quando alguém escolhe um PDF.
  const [pdfjs, worker] = await Promise.all([
    import('pdfjs-dist/legacy/build/pdf.min.mjs'),
    import('pdfjs-dist/legacy/build/pdf.worker.min.mjs?url'),
  ])
  pdfjs.GlobalWorkerOptions.workerSrc = worker.default
  return parseItau(await glyphsOf(pdfjs, data), today)
}
