// Fatura sintética no layout do Itaú: sem nenhum caractere de espaço, só vãos entre os pedaços.
// node test/make-fatura.ts > test/fatura-itau.pdf
export {} // módulo: `Text` não pode colidir com o do DOM
type Text = [x: number, y: number, text: string, right?: boolean]
const SIZE = 6
// Larguras da Helvetica (AFM) de ' ' a '~', em milésimos; a letra com acento tem a da letra sem.
const WIDTHS = [278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556, 556, 556, 556, 556,
  556, 556, 278, 278, 584, 584, 584, 556, 1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778, 667, 778, 722,
  667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556, 333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833,
  556, 556, 556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584]
const widthOf = (text: string): number =>
  [...text.normalize('NFD').replace(/\p{M}/gu, '')].reduce((sum, char) => sum + WIDTHS[char.charCodeAt(0) - 32]! * SIZE / 1000, 0)

/** Cada palavra em pedaços de 1 a 3 letras, como o PDF real; kerning de 0,08 em e espaço de 0,26 em. */
function draw([x, y, text, right]: Text): string {
  const words = text.split(' ')
  const pieces = words.flatMap((word, w) => (word.match(/.{1,3}/g) ?? []).map((piece, i) => ({ piece, gap: w && !i ? 0.26 : i ? 0.08 : 0 })))
  const width = pieces.reduce((sum, { piece, gap }) => sum + gap * SIZE + widthOf(piece), 0)
  let at = right ? x - width : x
  return pieces.map(({ piece, gap }) => {
    at += gap * SIZE
    const op = `BT /F1 ${SIZE} Tf 1 0 0 1 0 0 Tm ${at.toFixed(2)} ${y} Td (${piece.replace(/[()\\]/g, '\\$&')}) Tj ET`
    at += widthOf(piece)
    return op
  }).join('\n')
}

function table(x: number, top: number, title: string, rows: [string, string, string, string?][], what = 'ESTABELECIMENTO'): { texts: Text[]; y: number } {
  const right = x + 205
  const texts: Text[] = [[x, top, title], [x, top - 11, 'DATA'], [x + 28, top - 11, what], [right, top - 11, 'VALOR EM R$', true]]
  let y = top - 21
  for (const [day, name, amount, below] of rows) {
    texts.push([x, y, day], [x + 28, y, name], [right, y, amount, true])
    if (below) texts.push([x + 28, y -= 9, below])
    y -= 11
  }
  return { texts, y }
}

const summary: Text[] = [
  [60, 760, 'Resumo da fatura em R$'], [60, 740, 'Total da fatura anterior'], [300, 740, '480,00', true],
  [60, 700, 'Titular MARIA EXEMPLO DA SILVA'], [60, 688, 'Cartão 5555.XXXX.XXXX.1234'],
  [60, 670, 'Postagem: 01/01/2026'], [60, 660, 'Vencimento: 08/01/2026'], [60, 650, 'Emissão: 01/01/2026'],
]
const paid = table(60, 780, 'Pagamentos efetuados', [['08/12', 'PAGAMENTO EFETUADO', '-480,00']])
const bought = table(60, paid.y - 20, 'Lançamentos: compras e saques', [
  ['03/12', 'PADARIA PÃO QUENTE', '12,50', 'ALIMENTAÇÃO .VITORIA'],
  ['03/12', 'PADARIA PÃO QUENTE', '12,50', 'ALIMENTAÇÃO .VITORIA'],
  ['15/09', 'LOJA AURORA 04/10', '1.234,56', 'VESTUÁRIO .SAO PAULO'],
  ['31/10', 'CURSO (ONLINE) 02/12', '99,90', 'EDUCAÇÃO .SAO PAULO'],
])
const more = table(330, 780, 'Lançamentos: compras e saques', [
  ['20/12', 'UBER *TRIP', '23,45', 'TRANSPORTE .SAO PAULO'],
  ['22/12', 'LOJA AURORA', '- 50,00', 'VESTUÁRIO .SAO PAULO'],
  ['20/02', 'GELADEIRA 11/12', '200,00', 'CASA .VITORIA'],
])
const services = table(330, more.y - 20, 'Lançamentos: produtos e serviços', [
  ['01/01', 'Mensalidade - Plano do', '25,00', 'Anuidade Diferenciada'],
  ['28/12', 'ESTORNO ENCARGO', '-3,99'],
], 'PRODUTOS/SERVIÇOS')
const total: Text[] = [[330, services.y - 10, 'Total dos lançamentos atuais'], [535, services.y - 10, '1.553,92', true]]
const future = table(330, services.y - 40, 'Compras parceladas - próximas faturas', [['15/09', 'LOJA AURORA 05/10', '1.234,56']])

const pages = [summary, [...paid.texts, ...bought.texts, ...more.texts, ...services.texts, ...total, ...future.texts]]
const objects = ['<< /Type /Catalog /Pages 2 0 R >>',
  `<< /Type /Pages /Count ${pages.length} /Kids [${pages.map((_, i) => `${4 + i * 2} 0 R`).join(' ')}] >>`,
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>']
pages.forEach((texts, i) => {
  const content = texts.map(draw).join('\n')
  objects.push(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents ${5 + i * 2} 0 R >>`,
    `<< /Length ${content.length} >>\nstream\n${content}\nendstream`)
})
let pdf = '%PDF-1.7\n'
const offsets = objects.map((body, i) => {
  const at = pdf.length
  pdf += `${i + 1} 0 obj\n${body}\nendobj\n`
  return at
})
const xref = pdf.length
pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n${offsets.map((at) => `${String(at).padStart(10, '0')} 00000 n \n`).join('')}`
pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`
process.stdout.write(Buffer.from(pdf, 'latin1'))
