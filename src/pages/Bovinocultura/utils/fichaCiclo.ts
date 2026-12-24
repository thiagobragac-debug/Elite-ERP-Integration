import { quantia } from '../../../utils/format';
import { quantos } from '../../../lib/concordar';
// CONF-08: transforma o retorno de get_confinamento_ficha nos itens do painel "Ficha do ciclo".
interface FichaEvento {
  data: string;
  tipo: 'trato' | 'pesagem' | 'morte' | 'movimentacao';
  titulo: string;
  detalhe: string;
  valor: number | null;
}

export interface FichaCiclo {
  curral: string;
  status: string;
  data_inicio: string;
  data_fim: string | null;
  dias: number;
  dof_alvo: number | null;
  cabecas_entrada: number | null;
  cabecas_saida: number | null;
  mortes: number | null;
  peso_entrada: number | null;
  peso_final: number | null;
  gmd_realizado: number | null;
  /** nulo para quem não lê o Financeiro */
  custo_alimentacao: number | null;
  /** custo do ciclo (sem o boi magro) ÷ arrobas ganhas; só com check-out e permissão do Financeiro */
  custo_arroba?: number | null;
  tratos: number;
  kg_fornecidos: number;
  eventos: FichaEvento[];
}

interface ItemFicha {
  id: string;
  date: string;
  title: string;
  subtitle: string;
  value?: string;
  status: 'success' | 'warning' | 'info';
}

const brl = (n: number) =>
  n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL', minimumFractionDigits: 2 });

const STATUS_POR_TIPO: Record<FichaEvento['tipo'], ItemFicha['status']> = {
  trato: 'info',
  pesagem: 'success',
  morte: 'warning',
  movimentacao: 'info',
};

export function fichaParaItens(
  ficha: FichaCiclo,
  pen?: { nome_curral?: string },
  mercado?: { preco: number | null; fonte: string }
): ItemFicha[] {
  // A coluna mortes pode estar atrasada em relação às baixas registradas: vale o maior valor.
  const mortes = Math.max(
    ficha.mortes ?? 0,
    (ficha.eventos || []).filter((e) => e.tipo === 'morte').length
  );
  const cab = ficha.cabecas_entrada ? `${ficha.cabecas_entrada} cab.` : '';
  const resumo: ItemFicha[] = [
    {
      id: 'resumo',
      date: ficha.data_inicio,
      title: `Resumo — ${ficha.curral || pen?.nome_curral || 'curral'}`,
      subtitle:
        `${quantos(ficha.dias, 'dia', 'dias')} de cocho${ficha.dof_alvo ? ` (meta ${ficha.dof_alvo})` : ''} · ` +
        `${ficha.tratos} ${ficha.tratos === 1 ? 'trato' : 'tratos'}, ${Math.round(ficha.kg_fornecidos).toLocaleString('pt-BR')} kg fornecidos · ` +
        `${mortes} mortes${ficha.peso_entrada ? ` · entrada ${quantia(ficha.peso_entrada)} kg` : ''}`,
      value:
        ficha.custo_alimentacao == null
          ? cab
          : `${brl(ficha.custo_alimentacao)} em alimentação${cab ? ` · ${cab}` : ''}`,
      status: 'success',
    },
  ];
  const eventos = (ficha.eventos || []).map((e, i) => ({
    id: `ev-${i}`,
    date: e.data,
    title: e.titulo,
    subtitle: e.detalhe,
    value: e.tipo === 'trato' && e.valor != null ? brl(e.valor) : undefined,
    status: STATUS_POR_TIPO[e.tipo] ?? 'info',
  }));
  const fim: ItemFicha[] =
    ficha.status === 'archived' && ficha.data_fim
      ? [
          {
            id: 'fim',
            date: ficha.data_fim,
            title: 'Fechamento do lote',
            subtitle: [
              `GMD ${Number(ficha.gmd_realizado ?? 0)
                .toFixed(2)
                .replace('.', ',')} kg/dia`,
              ficha.custo_arroba ? `custo da @ produzida ${brl(Number(ficha.custo_arroba))}` : '',
              ficha.custo_arroba && mercado?.preco
                ? `@ hoje ${brl(mercado.preco)} (${mercado.fonte})`
                : '',
            ]
              .filter(Boolean)
              .join(' · '),
            value: ficha.peso_final ? `${quantia(ficha.peso_final)} kg (saída)` : undefined,
            status: 'warning',
          },
        ]
      : [];
  return [...resumo, ...eventos, ...fim];
}
