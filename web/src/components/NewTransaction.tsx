import type { State } from '../lib/types.ts'
import { BankDialog } from './BankDialog.tsx'
import { TransactionDialog } from './TransactionDialog.tsx'

/** "Novo lançamento": sem banco cadastrado, leva primeiro ao cadastro. */
export function NewTransaction({ data, needsBank, onClose }: { data: State; needsBank: boolean; onClose: () => void }) {
  return needsBank ? <BankDialog data={data} onClose={onClose} /> : <TransactionDialog data={data} onClose={onClose} />
}
