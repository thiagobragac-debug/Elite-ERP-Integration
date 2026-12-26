import { BarChart3 } from 'lucide-react';
import { CARTOES_DA_TELA, type CartaoDaTela } from '../../constants/cartoesDaTela';

/** Cartão que fica no lugar quando não há número para mostrar. */
export const cartaoSemDados = (cartao: CartaoDaTela, falhou = false) => ({
  ...cartao,
  value: '---',
  change: falhou ? 'Não foi possível carregar' : 'Sem dados',
  trend: 'neutral' as const,
  icon: BarChart3,
  color: '#94a3b8',
  isEmpty: true,
  progress: 0,
  sparkline: [],
  periodLabel: falhou ? 'Tente de novo' : 'Aguardando dados',
});

/** Os cartões do relatório; se vierem vazios, os 4 da tela com "---". */
export const cartoesFixos = <T>(
  relatorio: string | null,
  stats: T[] | undefined,
  falhou: boolean
) =>
  stats?.length
    ? stats
    : (((relatorio && CARTOES_DA_TELA[relatorio]) || []).map((c) =>
        cartaoSemDados(c, falhou)
      ) as unknown as T[]);
