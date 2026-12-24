/**
 * REL-05: quem estava, entrou e saiu do rebanho entre duas datas (cálculo puro). Mesma regra da função
 * `fn_rebanho_evolucao_calc` do banco (tela Evolução do Rebanho): os totais dos dois precisam bater.
 */
export interface AnimalDoPeriodo {
  id: string;
  sexo: string | null;
  data_nascimento: string | null;
  fazenda_id: string | null;
  status: string | null;
  origem: string | null;
  lote_compra_id: string | null;
  baixa_tipo: string | null;
  baixa_data: string | null;
  data_entrada: string | null;
  /** já no fuso de Brasília, AAAA-MM-DD */
  criado_em: string;
  atualizado_em: string;
  compra?: { data_chegada: string | null; data_compra: string | null } | null;
}

/** Transferência entre fazendas, em ordem de data dentro de cada animal. */
export interface TransferenciaFazenda {
  animal_id: string;
  dia: string;
  origem: string;
  destino: string;
}

export interface Permanencia<A> {
  animal: A;
  fazenda: string | null;
  inicio: string;
  fim: string | null;
  veioPorTransferencia: boolean;
  saiPorTransferencia: boolean;
  /** a outra ponta da transferência */
  deFazenda?: string;
  paraFazenda?: string;
}

const SAIRAM = new Set(['MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO']);
const FORA = new Set(['EXCLUIDO', 'A_CHEGAR']);
const nasceuAqui = (a: AnimalDoPeriodo) => /^nasc/i.test(a.origem || '');

export const dataDeEntrada = (a: AnimalDoPeriodo): string =>
  a.data_entrada ||
  a.compra?.data_chegada ||
  a.compra?.data_compra ||
  (nasceuAqui(a) && a.data_nascimento) ||
  a.criado_em;

const dataDeSaida = (a: AnimalDoPeriodo): string | null =>
  a.baixa_data || (SAIRAM.has((a.status || '').toUpperCase()) ? a.atualizado_em : null);

/** Trechos em que cada animal esteve em cada fazenda; com `fazendaId` nulo, a empresa é uma fazenda só. */
export function permanencias<A extends AnimalDoPeriodo>(
  animais: A[],
  transferencias: TransferenciaFazenda[],
  fazendaId: string | null
): Permanencia<A>[] {
  const porAnimal = new Map<string, TransferenciaFazenda[]>();
  if (fazendaId) {
    for (const t of transferencias) {
      if (t.origem && t.destino && t.origem !== t.destino) {
        porAnimal.set(t.animal_id, [...(porAnimal.get(t.animal_id) ?? []), t]);
      }
    }
  }
  const trechos: Permanencia<A>[] = [];
  for (const animal of animais) {
    if (FORA.has((animal.status || '').toUpperCase())) {
      continue;
    }
    const ts = porAnimal.get(animal.id) ?? [];
    const saida = dataDeSaida(animal);
    for (let i = 0; i <= ts.length; i++) {
      const anterior = ts[i - 1];
      const proxima = ts[i];
      const inicio = anterior ? anterior.dia : dataDeEntrada(animal);
      const fim = proxima ? proxima.dia : saida;
      trechos.push({
        animal,
        fazenda: anterior ? anterior.destino : (proxima?.origem ?? animal.fazenda_id),
        // entrada lançada depois da saída: vale a data da saída
        inicio: fim && fim < inicio ? fim : inicio,
        fim,
        veioPorTransferencia: !!anterior,
        saiPorTransferencia: !!proxima,
        deFazenda: anterior?.origem,
        paraFazenda: proxima?.destino,
      });
    }
  }
  return fazendaId ? trechos.filter((t) => t.fazenda === fazendaId) : trechos;
}

/** No rebanho ao fim do dia: quem saiu nesse dia já não conta. */
export const presentesEm = <A>(trechos: Permanencia<A>[], dia: string) =>
  trechos.filter((t) => t.inicio <= dia && (t.fim === null || t.fim > dia));

export type TipoMovimento =
  | 'Nascimento'
  | 'Compra'
  | 'Transferência recebida'
  | 'Outra entrada'
  | 'Morte'
  | 'Venda'
  | 'Abate'
  | 'Roubo ou extravio'
  | 'Transferência enviada'
  | 'Outra saída';

export interface Movimento<A> {
  dia: string;
  sentido: 'entrada' | 'saida';
  tipo: TipoMovimento;
  trecho: Permanencia<A>;
}

const TIPO_DA_BAIXA: Record<string, TipoMovimento> = {
  MORTE: 'Morte',
  VENDA: 'Venda',
  ABATE: 'Abate',
  ABATE_INTERNO: 'Abate',
  ROUBO_EXTRAVIO: 'Roubo ou extravio',
  TRANSFERENCIA: 'Transferência enviada',
};

export function movimentosEntre<A extends AnimalDoPeriodo>(
  trechos: Permanencia<A>[],
  inicio: string,
  fim: string
): Movimento<A>[] {
  const dentro = (d: string | null): d is string => d !== null && d >= inicio && d <= fim;
  const movimentos: Movimento<A>[] = [];
  for (const trecho of trechos) {
    const a = trecho.animal;
    if (dentro(trecho.inicio)) {
      movimentos.push({
        dia: trecho.inicio,
        sentido: 'entrada',
        tipo: trecho.veioPorTransferencia
          ? 'Transferência recebida'
          : nasceuAqui(a)
            ? 'Nascimento'
            : a.lote_compra_id
              ? 'Compra'
              : 'Outra entrada',
        trecho,
      });
    }
    if (dentro(trecho.fim)) {
      movimentos.push({
        dia: trecho.fim,
        sentido: 'saida',
        tipo: trecho.saiPorTransferencia
          ? 'Transferência enviada'
          : (TIPO_DA_BAIXA[a.baixa_tipo || ''] ?? 'Outra saída'),
        trecho,
      });
    }
  }
  return movimentos;
}

/** Meses completos de vida em uma data (como o `age()` do banco); null sem nascimento. */
export function mesesEm(nascimento: string | null, dia: string): number | null {
  if (!nascimento) {
    return null;
  }
  const [a1, m1, d1] = nascimento.slice(0, 10).split('-').map(Number);
  const [a2, m2, d2] = dia.split('-').map(Number);
  return Math.max(0, (a2 - a1) * 12 + (m2 - m1) - (d2 < d1 ? 1 : 0));
}

/** "Macho, 13 a 24 meses": a classificação que a GTA e a declaração de rebanho pedem. */
export function sexoEIdade(sexo: string | null, nascimento: string | null, dia: string): string {
  const s = sexo === 'M' ? 'Macho' : sexo === 'F' ? 'Fêmea' : 'Sem sexo';
  const m = mesesEm(nascimento, dia);
  const faixa =
    m === null
      ? 'sem idade'
      : m <= 12
        ? '0 a 12 meses'
        : m <= 24
          ? '13 a 24 meses'
          : m <= 36
            ? '25 a 36 meses'
            : 'acima de 36 meses';
  return `${s}, ${faixa}`;
}
