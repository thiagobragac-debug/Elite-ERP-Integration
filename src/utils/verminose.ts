/**
 * Controle de vermes e anemia de ovinos e caprinos: nota pela cor da mucosa do olho, de 1 (vermelha)
 * a 5 (branca). As contas por animal vêm prontas do banco (verminose_situacao); aqui ficam os totais,
 * os filtros da tela e a conferência antes de enviar.
 */
export interface SituacaoVermes {
  animal_id: string;
  brinco: string;
  nome: string | null;
  categoria: string | null;
  lote_id: string | null;
  lote: string | null;
  peso_atual: number | null;
  situacao_reprodutiva: string | null;
  data_avaliacao: string | null;
  nota: number | null;
  opg: number | null;
  nota_anterior: number | null;
  notas_altas_6m: number;
  doses_6m: number;
  ultima_dose: string | null;
  /** Nota 3, 4 ou 5 sem vermífugo depois dela. */
  tratar: boolean;
  /** Três notas altas ou oito doses em seis meses. */
  descarte: boolean;
}

/** Da nota 3 em diante o animal recebe vermífugo. */
export const NOTA_PARA_TRATAR = 3;
/** Avaliação mais velha que isto já não diz como o animal está. */
export const DIAS_AVALIACAO_VALE = 30;

export const CORES_DA_MUCOSA: Record<number, { nome: string; cor: string }> = {
  1: { nome: 'vermelha', cor: '#b91c1c' },
  2: { nome: 'rosa-avermelhada', cor: '#dc5b5b' },
  3: { nome: 'rosa', cor: '#e88b8b' },
  4: { nome: 'rosa-clara', cor: '#f3bcbc' },
  5: { nome: 'branca', cor: '#fbeaea' },
};

export type FiltroVermes = 'todos' | 'tratar' | 'sem_avaliacao' | 'descarte';

const diasDesde = (data: string, hoje: string): number =>
  Math.round((Date.parse(`${hoje}T00:00:00Z`) - Date.parse(`${data}T00:00:00Z`)) / 86_400_000);

export const precisaAvaliar = (l: SituacaoVermes, hoje: string): boolean =>
  !l.data_avaliacao || diasDesde(l.data_avaliacao.slice(0, 10), hoje) > DIAS_AVALIACAO_VALE;

export const filtrarVermes = (
  linhas: SituacaoVermes[],
  f: { filtro: FiltroVermes; loteId: string; busca: string },
  hoje: string
): SituacaoVermes[] => {
  const busca = f.busca.trim().toLowerCase();
  return linhas.filter(
    (l) =>
      (f.filtro !== 'tratar' || l.tratar) &&
      (f.filtro !== 'descarte' || l.descarte) &&
      (f.filtro !== 'sem_avaliacao' || precisaAvaliar(l, hoje)) &&
      (!f.loteId || (l.lote_id ?? 'SEM_LOTE') === f.loteId) &&
      (!busca || `${l.brinco} ${l.nome ?? ''}`.toLowerCase().includes(busca))
  );
};

export const resumoVermes = (linhas: SituacaoVermes[], hoje: string) => {
  const emDia = linhas.filter((l) => !precisaAvaliar(l, hoje));
  return {
    total: linhas.length,
    tratar: linhas.filter((l) => l.tratar).length,
    avaliados: emDia.length,
    descarte: linhas.filter((l) => l.descarte).length,
    /** Animais com nota baixa: os que a avaliação poupou de vermífugo. */
    poupados: emDia.filter((l) => (l.nota ?? 0) < NOTA_PARA_TRATAR).length,
  };
};

export interface Avaliacao {
  nota?: number;
  opg?: string;
}

/** Só vai quem recebeu nota. OPG sem nota ou ilegível para o envio, com o brinco na mensagem. */
export const itensDaAvaliacao = (
  linhas: Pick<SituacaoVermes, 'animal_id' | 'brinco'>[],
  notas: Record<string, Avaliacao>
): { itens: { animal_id: string; nota: number; opg: number | null }[]; erro: string | null } => {
  const itens: { animal_id: string; nota: number; opg: number | null }[] = [];
  for (const l of linhas) {
    const a = notas[l.animal_id];
    const opg = (a?.opg ?? '').trim().replace(/\./g, '');
    if (!a?.nota) {
      if (opg) {
        return { itens: [], erro: `Dê a nota de ${l.brinco}: só a contagem de ovos não basta.` };
      }
      continue;
    }
    if (opg && !(/^\d+$/.test(opg) && Number(opg) <= 100_000)) {
      return { itens: [], erro: `Confira a contagem de ovos de ${l.brinco}: use só números.` };
    }
    itens.push({ animal_id: l.animal_id, nota: a.nota, opg: opg ? Number(opg) : null });
  }
  return itens.length
    ? { itens, erro: null }
    : { itens, erro: 'Dê a nota de pelo menos um animal.' };
};
