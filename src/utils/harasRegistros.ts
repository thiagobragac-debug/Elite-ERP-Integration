import { diaCurto, diasEntre, idadeEmTexto, type ModoDaCompra, type PassoDaEgua } from './haras';
import { somarDiasData } from './date';

type Tom = PassoDaEgua['tom'];

// ─── Registros e prazos das associações ─────────────────────────────────────

export type TipoDeEnvio =
  | 'cobertura'
  | 'nascimento'
  | 'vistoria'
  | 'embriao_congelado'
  | TipoDaCompra;
/** O que a associação pede de um embrião comprado: não é de nenhum animal do plantel. */
export type TipoDaCompra = 'cobertura_compra' | 'laudo_compra' | 'nota_compra';

/** Uma coisa a enviar, como haras_registros devolve. */
export interface Pendencia {
  tipo: TipoDeEnvio;
  /** Vazio nas pendências de uma compra, que trazem `compra_id`. */
  animal_id?: string | null;
  evento_id?: string | null;
  embriao_id?: string | null;
  compra_id?: string | null;
  modo?: ModoDaCompra;
  fornecedor?: string | null;
  nome: string;
  registro: string | null;
  dono?: string | null;
  raca: string;
  associacao: string | null;
  /** Dia do nascimento ou da cobertura. */
  dia: string | null;
  garanhao: string | null;
  embrioes: string | null;
  gestacao?: number | null;
  prazo: string | null;
  so_dono: boolean;
  perde: boolean;
}

export interface EnvioFeito {
  id: string;
  tipo: TipoDeEnvio;
  animal_id: string | null;
  compra_id?: string | null;
  nome: string;
  associacao: string | null;
  prazo: string | null;
  enviado_em: string | null;
  dispensado: boolean;
  protocolo: string | null;
  observacao: string | null;
  embrioes: string | null;
  dia: string | null;
  registro: string | null;
}

export interface RegraDaRaca {
  raca: string;
  no_plantel: boolean;
  /** A conta mudou ou informou o prazo. */
  da_conta: boolean;
  /** O sistema já traz o prazo desta raça. */
  pronta: boolean;
  associacao: string | null;
  cobertura_como: 'semestre' | 'dias' | null;
  cobertura_dias: number | null;
  /** Último dia, "MM-DD". */
  cobertura_limite_1: string | null;
  cobertura_limite_2: string | null;
  nascimento_como: 'dias' | 'meses' | 'meses_fim_do_mes' | null;
  nascimento_prazo: number | null;
  congelado_meses: number | null;
  so_dono: boolean;
  perde: boolean;
  fonte: string | null;
}

export interface RegistrosDoHaras {
  pendencias: Pendencia[];
  enviados: EnvioFeito[];
  regras: RegraDaRaca[];
  resumo: { precisam: number; em_dia: number; com_dna: number };
}

export const NOME_DO_ENVIO: Record<TipoDeEnvio, string> = {
  cobertura: 'Comunicação de cobertura',
  nascimento: 'Pedido de registro do potro',
  vistoria: 'Vistoria do nascimento',
  embriao_congelado: 'Laudo do embrião congelado',
  cobertura_compra: 'Comunicação da cobertura',
  laudo_compra: 'Laudo de quem vendeu o embrião',
  nota_compra: 'Nota fiscal do embrião',
};

/** Uma linha da tela: as coberturas do mesmo prazo e os embriões da mesma coleta vão juntos. */
export interface LinhaPendente {
  chave: string;
  tipo: TipoDeEnvio;
  titulo: string;
  /** O que fazer, quando o título sozinho não diz. */
  apoio?: string;
  itens: Pendencia[];
  associacao: string | null;
  raca: string;
  prazo: string | null;
  /** Primeiro dia em que a associação recebe. */
  abre: string | null;
  so_dono: boolean;
  /** Fora do prazo: perde o registro, paga taxa, ou não se sabe (prazo informado pela conta). */
  atraso: 'perde' | 'taxa' | 'conferir';
}

const semestreDe = (dia: string) => (Number(dia.slice(5, 7)) <= 6 ? 1 : 2);
const semAcento = (t: string) => t.trim().toLowerCase();
export const regraDaRaca = (regras: RegraDaRaca[], raca: string): RegraDaRaca | undefined =>
  regras.find((r) => semAcento(r.raca) === semAcento(raca));

const daCompra = (p: Pendencia): { titulo: string; apoio?: string } | null => {
  if (!p.compra_id) {
    return null;
  }
  const comprado = p.modo === 'congelado' ? 'embrião congelado comprado' : 'embrião comprado';
  return p.tipo === 'cobertura_compra'
    ? { titulo: NOME_DO_ENVIO[p.tipo], apoio: 'confira se quem vendeu já enviou' }
    : p.tipo === 'laudo_compra'
      ? {
          titulo: `Laudo da ${p.modo === 'receptora' ? 'transferência' : 'coleta'}, com quem vendeu`,
          apoio: comprado,
        }
      : { titulo: NOME_DO_ENVIO[p.tipo], apoio: comprado };
};

export const linhasPendentes = (
  dados: Pick<RegistrosDoHaras, 'pendencias' | 'regras'>
): LinhaPendente[] => {
  const linhas = new Map<string, LinhaPendente>();
  for (const p of dados.pendencias) {
    const regra = regraDaRaca(dados.regras, p.raca);
    const semestre =
      p.tipo === 'cobertura' && p.dia && regra?.cobertura_como === 'semestre'
        ? semestreDe(p.dia)
        : null;
    const chave =
      p.tipo === 'cobertura'
        ? [p.tipo, semAcento(p.raca), p.prazo].join('|')
        : p.tipo === 'embriao_congelado'
          ? [p.tipo, p.animal_id, p.dia].join('|')
          : [p.tipo, p.compra_id ?? p.animal_id].join('|');
    const linha = linhas.get(chave);
    if (linha) {
      linha.itens.push(p);
      continue;
    }
    linhas.set(chave, {
      chave,
      tipo: p.tipo,
      titulo: semestre ? `Coberturas do ${semestre}º semestre` : NOME_DO_ENVIO[p.tipo],
      ...daCompra(p),
      itens: [p],
      associacao: p.associacao,
      raca: p.raca,
      prazo: p.prazo,
      // o envio abre no dia seguinte ao fim do semestre
      abre:
        semestre && p.dia
          ? semestre === 1
            ? `${p.dia.slice(0, 4)}-07-01`
            : `${Number(p.dia.slice(0, 4)) + 1}-01-01`
          : null,
      so_dono: p.tipo === 'cobertura' && p.so_dono,
      atraso: p.perde ? 'perde' : regra?.pronta && !regra.da_conta ? 'taxa' : 'conferir',
    });
  }
  return [...linhas.values()];
};

const emDias = (n: number) => `${n} ${n === 1 ? 'dia' : 'dias'}`;

export const seloDoPrazo = (prazo: string | null, hoje: string): { texto: string; tom: Tom } => {
  if (!prazo) {
    return { texto: 'Sem prazo', tom: 'neutral' };
  }
  const faltam = diasEntre(hoje, prazo);
  if (faltam < 0) {
    return { texto: `Venceu há ${emDias(-faltam)}`, tom: 'danger' };
  }
  return faltam === 0
    ? { texto: 'Vence hoje', tom: 'danger' }
    : { texto: emDias(faltam), tom: faltam <= 30 ? 'warning' : 'info' };
};

/** Linha de apoio do prazo: quando começa a receber e o que acontece com quem atrasou. */
export const detalheDoPrazo = (l: LinhaPendente, hoje: string): string | undefined => {
  if (!l.prazo) {
    return l.associacao ? undefined : 'Informe o prazo desta raça';
  }
  if (l.prazo < hoje) {
    return {
      perde: 'A associação não registra fora do prazo',
      taxa: 'A associação ainda aceita, com taxa',
      conferir: 'Confira com a associação se ainda aceita',
    }[l.atraso];
  }
  return l.abre && l.abre > hoje ? `Envio abre em ${diaCurto(l.abre, hoje)}` : undefined;
};

/** "E-26-05, E-26-06" → "E-26-05 e E-26-06". */
export const codigosPorExtenso = (codigos: string | null): string =>
  (codigos ?? '').replace(/, ([^,]+)$/, ' e $1');

/** "7 éguas" ou o nome do animal, e o que ajuda a reconhecer. */
export const quemEnvia = (
  l: LinhaPendente,
  hoje: string
): { principal: string; apoio?: string } => {
  const [p] = l.itens;
  const quando = p.dia ? diaCurto(p.dia, hoje) : null;
  if (p.compra_id) {
    return {
      principal: codigosPorExtenso(p.embrioes),
      apoio:
        l.tipo === 'cobertura_compra'
          ? `${p.nome} × ${p.garanhao}`
          : [p.fornecedor ?? p.nome, quando && `cobertura em ${quando}`]
              .filter(Boolean)
              .join(' · '),
    };
  }
  if (l.tipo === 'nascimento') {
    return { principal: p.nome, apoio: quando ? `nasceu em ${quando}` : undefined };
  }
  if (l.tipo === 'vistoria') {
    return {
      principal: p.nome,
      apoio: `gestação de ${p.gestacao} dias, nasceu em ${quando}`,
    };
  }
  if (l.tipo === 'embriao_congelado') {
    return {
      principal: l.itens.map((i) => i.embrioes).join(', '),
      apoio: `${p.nome}, cobertura em ${quando}`,
    };
  }
  const donos = l.so_dono ? [...new Set(l.itens.map((i) => i.dono).filter(Boolean))] : [];
  const apoio =
    donos.length > 0
      ? `quem comunica é o dono da égua: ${donos.join(', ')}`
      : l.itens.length === 1
        ? `cobertura em ${quando}${p.garanhao ? `, ${p.garanhao}` : ''}`
        : 'lista pronta para conferir';
  return {
    principal:
      l.itens.length === 1
        ? p.nome
        : new Set(l.itens.map((i) => i.animal_id)).size === l.itens.length
          ? `${l.itens.length} éguas`
          : `${l.itens.length} coberturas`,
    apoio,
  };
};

const DIAS_DO_CARTAO = 60;

/** Números dos cartões da tela Registros. */
export const contasDosPrazos = (linhas: LinhaPendente[], hoje: string) => {
  const comPrazo = linhas.filter((l) => l.prazo).sort((a, b) => (a.prazo! < b.prazo! ? -1 : 1));
  const vencidos = comPrazo.filter((l) => l.prazo! < hoje);
  const limite = somarDiasData(hoje, DIAS_DO_CARTAO);
  const vencem = comPrazo.filter((l) => l.prazo! >= hoje && l.prazo! <= limite);
  const coberturas = comPrazo.filter((l) => l.tipo === 'cobertura');
  return {
    vencem: vencem.length,
    vencidos: vencidos.length,
    primeiro: vencem[0]?.prazo ?? null,
    coberturas: linhas
      .filter((l) => l.tipo === 'cobertura')
      .reduce((n, l) => n + l.itens.length, 0),
    proximaCobertura: coberturas.find((l) => l.prazo! >= hoje) ?? coberturas[0] ?? null,
  };
};

const diaEMes = (mmdd: string) => `${mmdd.slice(3)}/${mmdd.slice(0, 2)}`;

export const textoDaCobertura = (r: RegraDaRaca): string =>
  r.cobertura_como === 'semestre'
    ? `1º semestre: 01/07 a ${diaEMes(r.cobertura_limite_1!)}. 2º semestre: 01/01 a ${diaEMes(r.cobertura_limite_2!)}`
    : r.cobertura_como === 'dias'
      ? `${emDias(r.cobertura_dias!)} depois da cobertura`
      : 'A preencher';

export const textoDoPotro = (r: RegraDaRaca): string => {
  if (!r.nascimento_como) {
    return 'A preencher';
  }
  const n = r.nascimento_prazo!;
  const meses = `${n} ${n === 1 ? 'mês' : 'meses'}`;
  return r.nascimento_como === 'dias'
    ? `${emDias(n)} depois do nascimento`
    : r.nascimento_como === 'meses'
      ? `${meses} depois do nascimento`
      : `${meses} depois do fim do mês em que nasceu`;
};

/** "15/08" → "08-15". O banco recusa o dia que não existe. */
export const mesEDia = (texto: string): string | null => {
  const m = texto.trim().match(/^(\d{1,2})\/(\d{1,2})$/);
  return m ? `${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}` : null;
};
export const diaDoLimite = (mmdd: string | null): string => (mmdd ? diaEMes(mmdd) : '');

// ─── Potros ─────────────────────────────────────────────────────────────────

export type EtapaDoPotro = 'ao_pe' | 'desmamado' | 'doma' | 'pronto';

export interface PotroDoHaras {
  id: string;
  nome: string;
  brinco: string;
  sexo: string | null;
  raca: string | null;
  fazenda_id: string | null;
  data_nascimento: string | null;
  pai_nome: string | null;
  mae_nome: string | null;
  etapa: EtapaDoPotro;
  data_desmama: string | null;
  desmama_prevista: string | null;
  peso_atual: number | null;
  data_ultima_pesagem: string | null;
  doma: {
    inicio: string;
    previsao: string | null;
    fim: string | null;
    domador: string | null;
    observacao: string | null;
  } | null;
  registro: 'registrado' | 'pedido' | 'falta' | 'nao_vai';
  registro_prazo: string | null;
}

export const ETAPAS_DO_POTRO: { id: EtapaDoPotro; nome: string; vazia: string }[] = [
  { id: 'ao_pe', nome: 'Ao pé da mãe', vazia: 'Nenhum potro ao pé da mãe.' },
  { id: 'desmamado', nome: 'Desmamados', vazia: 'Nenhum potro desmamado esperando a doma.' },
  { id: 'doma', nome: 'Em doma', vazia: 'Nenhum potro em doma.' },
  {
    id: 'pronto',
    nome: 'Prontos',
    vazia:
      'Nenhum potro pronto. Quem termina a doma vem para cá e segue para o plantel ou para a venda.',
  },
];

const mesesEntre = (de: string, ate: string): number => {
  const [a1, m1, d1] = de.split('-').map(Number);
  const [a2, m2, d2] = ate.split('-').map(Number);
  return Math.max((a2 - a1) * 12 + (m2 - m1) - (d2 < d1 ? 1 : 0), 0);
};

export const idadeNoDia = (nascimento: string | null, dia: string): string => {
  if (!nascimento) {
    return 'Idade não informada';
  }
  const meses = mesesEntre(nascimento, dia);
  return meses === 0 ? emDias(Math.max(diasEntre(nascimento, dia), 0)) : idadeEmTexto(meses);
};

export const paisDoPotro = (p: Pick<PotroDoHaras, 'pai_nome' | 'mae_nome'>): string =>
  p.pai_nome || p.mae_nome
    ? `${p.pai_nome ?? 'pai não informado'} × ${p.mae_nome ?? 'mãe não informada'}`
    : 'Pais não informados';

export const seloDoRegistro = (
  p: Pick<PotroDoHaras, 'registro' | 'registro_prazo'>,
  hoje: string
): { texto: string; tom: Tom } => {
  if (p.registro !== 'falta') {
    return {
      registrado: { texto: 'Registrado', tom: 'active' as const },
      pedido: { texto: 'Registro pedido', tom: 'info' as const },
      nao_vai: { texto: 'Não vai a registro', tom: 'neutral' as const },
    }[p.registro];
  }
  if (!p.registro_prazo) {
    return { texto: 'Registro sem prazo', tom: 'neutral' };
  }
  const { texto, tom } = seloDoPrazo(p.registro_prazo, hoje);
  return {
    texto: p.registro_prazo < hoje ? 'Registro vencido' : `Registro: ${texto.toLowerCase()}`,
    tom,
  };
};

const NOME_DO_MES = [
  'janeiro',
  'fevereiro',
  'março',
  'abril',
  'maio',
  'junho',
  'julho',
  'agosto',
  'setembro',
  'outubro',
  'novembro',
  'dezembro',
];
export const mesPorExtenso = (dia: string): string => NOME_DO_MES[Number(dia.slice(5, 7)) - 1];

/** O selo do cartão: na doma fala da doma; antes dela, do registro. */
export const seloDoPotro = (p: PotroDoHaras, hoje: string): { texto: string; tom: Tom } => {
  if (p.etapa === 'pronto' && p.doma?.fim) {
    return { texto: `Pronto em ${diaCurto(p.doma.fim, hoje)}`, tom: 'active' };
  }
  if (p.etapa !== 'doma' || !p.doma) {
    return seloDoRegistro(p, hoje);
  }
  const { inicio, previsao } = p.doma;
  if (previsao && previsao < hoje) {
    return { texto: 'Passou da previsão', tom: 'warning' };
  }
  return previsao && diasEntre(hoje, previsao) <= 45
    ? { texto: `Termina em ${mesPorExtenso(previsao)}`, tom: 'info' }
    : { texto: `${mesesEntre(inicio, hoje) + 1}º mês de doma`, tom: 'info' };
};

/** Pesagens em ordem, com a idade no dia e o ganho desde a anterior. */
export const curvaDoPotro = <T extends { data: string; peso: number }>(
  pesagens: T[],
  nascimento: string | null
) =>
  [...pesagens]
    .sort((a, b) => (a.data < b.data ? -1 : 1))
    .map((p, i, todas) => {
      const antes = todas[i - 1];
      const dias = antes ? diasEntre(antes.data, p.data) : 0;
      return {
        ...p,
        idade: nascimento ? idadeNoDia(nascimento, p.data) : null,
        ganho: antes && dias > 0 ? (p.peso - antes.peso) / dias : null,
      };
    });
