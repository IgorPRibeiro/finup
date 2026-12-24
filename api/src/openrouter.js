const API = 'https://openrouter.ai/api/v1'

const ENTRY_SCHEMA = {
  type: 'object',
  additionalProperties: false,
  required: ['kind', 'amount', 'description', 'date'],
  properties: {
    kind: { type: 'string', enum: ['expense', 'income', 'unknown'] },
    amount: { type: ['number', 'null'], description: 'Valor positivo em reais' },
    description: { type: 'string', description: 'Onde/o quê, curto. Ex.: "Padaria"' },
    date: { type: ['string', 'null'], description: 'YYYY-MM-DD; null se não citada' },
  },
}

// Financial voice data: never route to providers that train on or retain prompts.
const PROVIDER = { data_collection: 'deny' }

async function call(path, body) {
  const response = await fetch(API + path, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${process.env.OPENROUTER_API_KEY}`,
      'Content-Type': 'application/json',
      'X-Title': 'finup-api',
    },
    body: JSON.stringify({ ...body, provider: PROVIDER }),
    signal: AbortSignal.timeout(20_000),
  })
  // The body stays out: it can repeat what was said.
  if (!response.ok) throw Object.assign(new Error(`OpenRouter ${path} ${response.status}`), { status: response.status })
  return response.json()
}

export async function transcribe(audio) {
  const { text } = await call('/audio/transcriptions', {
    model: 'openai/whisper-large-v3-turbo',
    input_audio: { data: Buffer.from(audio).toString('base64'), format: 'm4a' },
    language: 'pt',
  })
  return text.trim()
}

/** Turns "gastei R$15 hoje na padaria" into { kind, amount, description, date }. */
export async function extractEntry(transcript, today) {
  const response = await call('/chat/completions', {
    model: 'deepseek/deepseek-v4.1-flash',
    messages: [
      {
        role: 'system',
        content:
          `Hoje é ${today} (America/Sao_Paulo). Classifique a fala como gasto (expense: comprei, paguei, gastei, saiu), ` +
          'entrada (income: recebi, salário, bônus, pix recebido, entrou) ou unknown se não for um lançamento. ' +
          'Converta datas relativas ("hoje", "ontem") para YYYY-MM-DD.',
      },
      { role: 'user', content: transcript },
    ],
    response_format: { type: 'json_schema', json_schema: { name: 'entry', strict: true, schema: ENTRY_SCHEMA } },
  })
  const text = response.choices?.[0]?.message?.content
  if (!text) throw new Error('OpenRouter /chat/completions: sem content')
  return JSON.parse(text)
}
