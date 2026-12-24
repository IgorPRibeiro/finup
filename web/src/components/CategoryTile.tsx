import type { Category } from '../lib/types.ts'
import { categoryPath, Icon } from './Icon.tsx'

export function CategoryTile({ category, size = 22 }: { category: Category | undefined; size?: number }) {
  return (
    <span className="tile" style={{ color: category?.color ?? '#AEAEB2' }}>
      <Icon d={categoryPath(category?.icon ?? 'dots')} size={size} />
    </span>
  )
}
