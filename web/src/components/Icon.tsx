import type { CSSProperties } from 'react'

// Ícones de categoria do design: [nome falado, path 24x24].
export const CATEGORY_ICONS: Record<string, [string, string]> = {
  cart: ['Carrinho', 'M2 3h3l2.6 12.2a2 2 0 0 0 2 1.6h8.2a2 2 0 0 0 2-1.5L21.5 8H6.2M9 20.5h.01M18 20.5h.01'],
  car: ['Carro', 'M4 16v-4l2.2-5.2A2 2 0 0 1 8 5.5h8a2 2 0 0 1 1.8 1.3L20 12v4a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1zM4 12h16M6 17v2M18 17v2'],
  home: ['Casa', 'M3 10.5 12 3l9 7.5M5 9v11a1 1 0 0 0 1 1h4v-6h4v6h4a1 1 0 0 0 1-1V9'],
  bolt: ['Raio', 'M13 2 4 14h7l-1 8 9-12h-7z'],
  heart: ['Coração', 'M20.8 6.6a5 5 0 0 0-8.8-2.1 5 5 0 0 0-8.8 2.1C2.4 11 7 15.3 12 20c5-4.7 9.6-9 8.8-13.4z'],
  film: ['Filme', 'M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2zM7 4v16M17 4v16M3 9h4M3 15h4M17 9h4M17 15h4'],
  bag: ['Sacola', 'M6 7h12l1 14H5zM9 7a3 3 0 0 1 6 0'],
  cup: ['Café', 'M4 8h13v6a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5zM17 9h1.5a2.5 2.5 0 0 1 0 5H17M8 2v3M12 2v3'],
  book: ['Livro', 'M4 19V5a2 2 0 0 1 2-2h14v14H6a2 2 0 0 0 0 4h14v-4'],
  phone: ['Celular', 'M8 2h8a1 1 0 0 1 1 1v18a1 1 0 0 1-1 1H8a1 1 0 0 1-1-1V3a1 1 0 0 1 1-1zM11 18h2'],
  briefcase: ['Maleta', 'M5 7h14a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2zM9 7V5a1 1 0 0 1 1-1h4a1 1 0 0 1 1 1v2M3 13h18'],
  laptop: ['Notebook', 'M6.5 5h11A1.5 1.5 0 0 1 19 6.500v8.500H5V6.500A1.500 1.500 0 0 1 6.500 5zM3 19h18'],
  trend: ['Gráfico', 'M3 17l6-6 4 4 8-8M15 7h6v6'],
  gift: ['Presente', 'M4 8h16v4H4zM5 12v8h14v-8M12 8v12M12 8C10.500 5 7 4.500 7 6.800 7 8 9 8 12 8zM12 8c1.500-3 5-3.500 5-1.200C17 8 15 8 12 8z'],
  refund: ['Reembolso', 'M3 12a9 9 0 1 0 3-6.700L3 8M3 3v5h5'],
  dots: ['Outros', 'M5 11.3a.7.7 0 1 0 .01 0zM12 11.3a.7.7 0 1 0 .01 0zM19 11.3a.7.7 0 1 0 .01 0z'],
}

/** Paleta de cores do design para bancos e categorias. */
export const COLORS: [string, string][] = [
  ['#0A84FF', 'Azul'], ['#64D2FF', 'Ciano'], ['#63E6E2', 'Menta'], ['#30D158', 'Verde'], ['#FFD60A', 'Amarelo'], ['#FF9F0A', 'Laranja'],
  ['#FF453A', 'Vermelho'], ['#FF6482', 'Rosa'], ['#BF5AF2', 'Roxo'], ['#7D7AFF', 'Índigo'], ['#D4A373', 'Areia'], ['#AEAEB2', 'Cinza'],
]

type Props = { d: string; size?: number; width?: number; className?: string; style?: CSSProperties }

export function Icon({ d, size = 20, width = 2, className, style }: Props) {
  return (
    <svg className={className} style={style} width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={width} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d={d} />
    </svg>
  )
}

export const categoryPath = (icon: string): string => (CATEGORY_ICONS[icon] ?? CATEGORY_ICONS.dots!)[1]
