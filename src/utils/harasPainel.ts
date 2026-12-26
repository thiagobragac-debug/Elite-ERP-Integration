import {
  diaCurto,
  diasEntre,
  nomeDoPapel,
  passoDaEgua,
  passoDaPrenhez,
  textoDoControle,
  type EguaAcompanhada,
  type EguaPrenhe,
  type PassoDaEgua,
} from './haras';
import type { LinhaPendente } from './harasRegistros';
import { somarDiasData } from './date';

type Tom = PassoDaEgua['tom'];

/** Uma linha de "Fazer hoje". */
export interface TarefaDoHaras {
  chave: string;
  quem: string;
  apoio?: string;
  oQue: string;
  tom: Tom;
  porque: string;
  /** Tela onde a tarefa se cumpre; a da égua já abre o lançamento dela. */
  para: string;
}

/** Item do calendário sanitário que venceu ou foi agendado, com quantos cavalos. */
export interface ManejoDoCalendario {
  item_id: string;
  nome: string;
  cavalos: number;
  venceu: string | null;
  agendada: string | null;
}

/** Manejo marcado para um dia, fora do calendário. */
export interface ManejoAgendado {
  id: string;
  quem: string;
  nome: string;
  data: string;
}

const dias = (n: number) => `${n} ${n === 1 ? 'dia' : 'dias'}`;
const cavalos = (n: number) => `${n} ${n === 1 ? 'cavalo' : 'cavalos'}`;

const motivoDaEgua = (e: EguaAcompanhada, acao: PassoDaEgua['acao'], hoje: string): string => {
  if ((acao === 'coletar' || acao === 'ultrassom') && (e.ovulacao || e.cobertura_data)) {
    const desde = (e.ovulacao ?? e.cobertura_data) as string;
    return `${dias(diasEntre(desde, hoje))} depois da ${e.ovulacao ? 'ovulação' : 'cobertura'}`;
  }
  return e.controle_data
    ? `${textoDoControle(e).principal} em ${diaCurto(e.controle_data, hoje)}`
    : 'Ainda sem controle';
};

const URGENCIA: Record<Tom, number> = { danger: 0, warning: 1, info: 2, active: 2, neutral: 2 };

/** O que fazer hoje: a égua no dia do passo dela, o exame da prenhe e o manejo que venceu. O atrasado vem primeiro. */
export const tarefasDeHoje = (
  dados: {
    eguas: EguaAcompanhada[];
    prenhezes: EguaPrenhe[];
    calendario: ManejoDoCalendario[];
    agendados: ManejoAgendado[];
  },
  hoje: string
): TarefaDoHaras[] => {
  const tarefas: TarefaDoHaras[] = [];
  for (const e of dados.eguas) {
    const passo = e.ativa ? passoDaEgua(e, hoje) : null;
    if (passo?.paraHoje) {
      tarefas.push({
        chave: `egua-${e.id}`,
        quem: e.nome,
        apoio: nomeDoPapel(e.papel, 'F'),
        oQue: passo.texto,
        tom: passo.tom,
        porque: motivoDaEgua(e, passo.acao, hoje),
        para: `/haras/reproducao?egua=${e.id}`,
      });
    }
  }
  for (const p of dados.prenhezes) {
    const passo = passoDaPrenhez(p, hoje);
    // o parto tem quadro próprio ao lado
    if (p.passo === 'ultrassom' && passo.paraHoje) {
      tarefas.push({
        chave: `prenhe-${p.id}`,
        quem: p.nome,
        apoio: nomeDoPapel(p.papel, 'F'),
        oQue: passo.texto,
        tom: passo.tom,
        porque: p.dia_zero ? `${dias(diasEntre(p.dia_zero, hoje))} de prenhez` : 'Exame da prenhez',
        para: `/haras/reproducao?tab=PRENHEZES&egua=${p.id}`,
      });
    }
  }
  for (const m of dados.calendario) {
    tarefas.push({
      chave: `calendario-${m.item_id}`,
      quem: cavalos(m.cavalos),
      apoio: 'Saúde',
      oQue: m.nome,
      tom: m.venceu ? 'danger' : m.agendada ? 'warning' : 'neutral',
      porque: m.venceu
        ? `Venceu em ${diaCurto(m.venceu, hoje)}`
        : m.agendada
          ? `Agendado para ${diaCurto(m.agendada, hoje)}`
          : 'Ainda não foi feito',
      para: '/haras/saude',
    });
  }
  for (const m of dados.agendados) {
    tarefas.push({
      chave: `agendado-${m.id}`,
      quem: m.quem,
      apoio: 'Saúde',
      oQue: m.nome,
      tom: m.data < hoje ? 'danger' : 'warning',
      porque: `Agendado para ${m.data === hoje ? 'hoje' : diaCurto(m.data, hoje)}`,
      para: '/haras/saude',
    });
  }
  return tarefas.sort((a, b) => URGENCIA[a.tom] - URGENCIA[b.tom]);
};

export const DIAS_DO_PARTO = 60;
const DIAS_DA_VIGILIA = 15;

/** Partos até 60 dias à frente, e os que passaram do dia sem lançamento. */
export const partosPrevistos = <T extends Pick<EguaPrenhe, 'parto_previsto'>>(
  prenhezes: T[],
  hoje: string
): (T & { parto_previsto: string })[] =>
  prenhezes
    .filter(
      (p): p is T & { parto_previsto: string } =>
        !!p.parto_previsto && diasEntre(hoje, p.parto_previsto) <= DIAS_DO_PARTO
    )
    .sort((a, b) => (a.parto_previsto < b.parto_previsto ? -1 : 1));

export const seloDoParto = (previsto: string, hoje: string): { texto: string; tom: Tom } => {
  const faltam = diasEntre(hoje, previsto);
  if (faltam < 0) {
    return { texto: `Passou ${dias(-faltam)}`, tom: 'danger' };
  }
  return {
    texto: faltam === 0 ? 'Hoje' : dias(faltam),
    tom: faltam <= DIAS_DA_VIGILIA ? 'warning' : 'neutral',
  };
};

/** Linha de apoio da égua no quadro de partos. */
export const criaDe = (
  p: Pick<EguaPrenhe, 'garanhao_nome' | 'doadora_nome' | 'cria_muar'>
): string | undefined =>
  [
    p.garanhao_nome && `cria de ${p.garanhao_nome}`,
    p.doadora_nome && `embrião de ${p.doadora_nome}`,
    p.cria_muar && 'será muar',
  ]
    .filter(Boolean)
    .join(' · ') || undefined;

/** Prazos vencidos e os que vencem em 60 dias, na ordem: os mesmos que o cartão conta. */
export const prazosDoPainel = (linhas: LinhaPendente[], hoje: string): LinhaPendente[] => {
  const limite = somarDiasData(hoje, 60);
  return linhas
    .filter((l) => l.prazo && l.prazo <= limite)
    .sort((a, b) => (a.prazo! < b.prazo! ? -1 : 1));
};
