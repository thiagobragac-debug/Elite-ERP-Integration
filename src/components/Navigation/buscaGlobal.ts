// UX-04: busca de dados (animal, parceiro, lote, título, máquina) na paleta de comandos.
// Cada grupo só é consultado se a tela de destino aparece no menu do usuário (perfil + plano).

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Consulta = any;

export interface ResultadoBusca {
  id: string;
  titulo: string;
  subtitulo: string;
  grupo: string;
  path: string;
}

interface GrupoBusca {
  grupo: string;
  tabela: string;
  colunas: string;
  buscar: string[];
  /** Telas de destino possíveis, em ordem; vale a primeira que o usuário enxerga. */
  destinos: string[];
  porFazenda: boolean;
  semExcluidos?: boolean;
  mapear: (r: Record<string, unknown>) => { titulo: string; subtitulo: string; detalhe?: string };
}

const txt = (v: unknown) => (v == null ? '' : String(v));
const moeda = (v: unknown) =>
  Number(v ?? 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const dataBR = (v: unknown) => (v ? txt(v).slice(0, 10).split('-').reverse().join('/') : '');

export const GRUPOS_BUSCA: GrupoBusca[] = [
  {
    grupo: 'Animais',
    tabela: 'animais',
    colunas: 'id, brinco, brinco_eletronico, nome',
    buscar: ['brinco', 'brinco_eletronico', 'nome'],
    destinos: ['/bovinocultura/animal'],
    porFazenda: true,
    semExcluidos: true,
    mapear: (r) => ({
      titulo: `Brinco ${txt(r.brinco)}`,
      subtitulo: txt(r.nome) || txt(r.brinco_eletronico),
      detalhe: txt(r.id),
    }),
  },
  {
    grupo: 'Parceiros',
    tabela: 'parceiros',
    colunas: 'id, nome, fantasia, cnpj_cpf, is_customer, is_supplier',
    buscar: ['nome', 'fantasia', 'cnpj_cpf'],
    destinos: ['/vendas/parceiros', '/compras/fornecedores'],
    porFazenda: false,
    mapear: (r) => ({ titulo: txt(r.nome), subtitulo: txt(r.cnpj_cpf) }),
  },
  {
    grupo: 'Lotes',
    tabela: 'lotes',
    colunas: 'id, nome',
    buscar: ['nome'],
    destinos: ['/bovinocultura/lote'],
    porFazenda: true,
    semExcluidos: true,
    mapear: (r) => ({ titulo: txt(r.nome), subtitulo: 'Lote' }),
  },
  {
    grupo: 'Contas a pagar',
    tabela: 'contas_pagar',
    colunas: 'id, descricao, documento, valor_total, data_vencimento',
    buscar: ['descricao', 'documento'],
    destinos: ['/financeiro/pagar'],
    porFazenda: true,
    mapear: (r) => ({
      titulo: txt(r.descricao) || txt(r.documento) || 'Conta a pagar',
      subtitulo: `${moeda(r.valor_total)} · vence ${dataBR(r.data_vencimento)}`,
    }),
  },
  {
    grupo: 'Contas a receber',
    tabela: 'contas_receber',
    colunas: 'id, descricao, documento, valor_total, data_vencimento',
    buscar: ['descricao', 'documento'],
    destinos: ['/financeiro/receber'],
    porFazenda: true,
    mapear: (r) => ({
      titulo: txt(r.descricao) || txt(r.documento) || 'Conta a receber',
      subtitulo: `${moeda(r.valor_total)} · vence ${dataBR(r.data_vencimento)}`,
    }),
  },
  {
    grupo: 'Máquinas',
    tabela: 'maquinas',
    colunas: 'id, nome, placa, patrimonio',
    buscar: ['nome', 'placa', 'patrimonio'],
    destinos: ['/frota/maquina'],
    porFazenda: true,
    mapear: (r) => ({ titulo: txt(r.nome), subtitulo: txt(r.placa) || txt(r.patrimonio) }),
  },
];

/** Tira o que quebra o filtro `or()` do PostgREST e o que age como curinga. */
export function limparTermo(termo: string): string {
  return termo
    .replace(/[,()%*\\"']/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

export const MIN_CARACTERES_BUSCA = 3;
export const POR_GRUPO = 5;

export async function buscarNosDados(
  termoBruto: string,
  ctx: {
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    cliente: { from: (t: string) => any };
    tenantId: string | null;
    aplicarFazenda: (q: Consulta) => Consulta;
    destinosVisiveis: Set<string>;
  }
): Promise<ResultadoBusca[]> {
  const termo = limparTermo(termoBruto);
  if (termo.length < MIN_CARACTERES_BUSCA || !ctx.tenantId) {
    return [];
  }
  const grupos = GRUPOS_BUSCA.map((g) => ({
    g,
    destino: g.destinos.find((d) => ctx.destinosVisiveis.has(d)),
  })).filter((x): x is { g: GrupoBusca; destino: string } => !!x.destino);

  const listas = await Promise.all(
    grupos.map(async ({ g, destino }) => {
      let q: Consulta = ctx.cliente
        .from(g.tabela)
        .select(g.colunas)
        .eq('tenant_id', ctx.tenantId)
        .or(g.buscar.map((c) => `${c}.ilike.%${termo}%`).join(','))
        .limit(POR_GRUPO);
      if (g.semExcluidos) {
        q = q.is('deleted_at', null);
      }
      if (g.porFazenda) {
        q = ctx.aplicarFazenda(q);
      }
      const { data, error } = await q;
      if (error || !Array.isArray(data)) {
        return [] as ResultadoBusca[];
      }
      return data.map((r: Record<string, unknown>): ResultadoBusca => {
        const m = g.mapear(r);
        return {
          id: `${g.tabela}-${txt(r.id)}`,
          titulo: m.titulo,
          subtitulo: m.subtitulo,
          grupo: g.grupo,
          path: g.tabela === 'animais' ? `${destino}/${txt(r.id)}` : destino,
        };
      });
    })
  );
  return listas.flat();
}
