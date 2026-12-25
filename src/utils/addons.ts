// PCT-02 · SAAS-08 — textos e tipos da contratação de módulos extras (add-ons). O cálculo (pro rata, bloqueios, vigência,
// o que passa do limite sem o add-on) vem do servidor (fn_saas_calcular_addon via Edge Function saas-addon-subscribe com
// dry_run); aqui só se transforma em frase.
import { dataCurta, formatarReais, type Excedente, type TextoDaTroca } from './trocaDePlano';

export type AcaoAddon = 'add' | 'cancel';
export type TipoAddon = 'contratar' | 'reativar' | 'cancelar' | 'ja_contratado' | 'pendente';

export interface SimulacaoAddon {
  acao: AcaoAddon;
  tipo: TipoAddon;
  addon: { id: string; nome: string; tipo: string | null; preco_mensal: number };
  valor_agora: number;
  /** quanto o módulo custa por ciclo do plano (no plano anual, 12 mensalidades dele) */
  valor_ciclo_addon: number;
  valor_proximo_ciclo: number;
  vigencia: string | null;
  dias_restantes: number | null;
  dias_ciclo: number | null;
  piso_aplicado: boolean;
  excedentes: Excedente[];
  bloqueio: string | null;
  tenant_addon_id: string | null;
  status_atual: 'pending' | 'active' | 'canceled' | null;
}

/** Contratação como a tela a lê (saas_tenant_addons). */
export interface ContratacaoAddon {
  id: string;
  addon_id: string;
  status: 'pending' | 'active' | 'canceled' | string;
  current_period_end: string | null;
}

export type SituacaoAddon = 'disponivel' | 'pendente' | 'ativo' | 'cancelado';

/**
 * Em que pé está o add-on para este cliente. "Cancelado" ainda vale até o fim do ciclo pago; depois disso volta a
 * "disponível" (contratar de novo é uma contratação nova, com cobrança).
 */
export function situacaoDoAddon(
  addonId: string,
  contratacoes: ContratacaoAddon[],
  agora: Date = new Date()
): { situacao: SituacaoAddon; contratacao: ContratacaoAddon | null } {
  const dele = contratacoes.filter((c) => c.addon_id === addonId);
  const ativo = dele.find((c) => c.status === 'active');
  if (ativo) {
    return { situacao: 'ativo', contratacao: ativo };
  }
  const pendente = dele.find((c) => c.status === 'pending');
  if (pendente) {
    return { situacao: 'pendente', contratacao: pendente };
  }
  const vigente = dele.find(
    (c) =>
      c.status === 'canceled' &&
      !!c.current_period_end &&
      new Date(c.current_period_end).getTime() > agora.getTime()
  );
  if (vigente) {
    return { situacao: 'cancelado', contratacao: vigente };
  }
  return { situacao: 'disponivel', contratacao: null };
}

const numero = (v: number) => Number(v).toLocaleString('pt-BR');

/** Sem o módulo, o limite do plano cai: "Hoje você usa 2.140 animais; sem este módulo o limite do plano é 500." */
export function rotuloExcedenteAddon(e: Excedente): string {
  const nome =
    e.recurso === 'usuarios' ? 'usuários' : e.recurso === 'animais' ? 'animais' : e.recurso;
  if (e.nome) {
    return e.limite > 0
      ? `Hoje você tem ${numero(e.uso)} ${nome} em ${e.nome}; sem este módulo o limite do plano é ${numero(e.limite)}.`
      : `Hoje você tem ${numero(e.uso)} ${nome} em ${e.nome}; sem este módulo o seu plano não inclui esta criação.`;
  }
  return `Hoje você usa ${numero(e.uso)} ${nome}; sem este módulo o limite do plano é ${numero(e.limite)}.`;
}

/** O que a confirmação diz ao cliente, conforme a ação. */
export function textoDoAddon(s: SimulacaoAddon): TextoDaTroca {
  const { nome } = s.addon;
  if (s.bloqueio) {
    return {
      titulo: s.acao === 'cancel' ? 'Não dá para cancelar agora' : 'Não dá para contratar agora',
      linhas: [s.bloqueio],
      podeConfirmar: false,
      rotuloConfirmar: '',
    };
  }
  if (s.acao === 'cancel') {
    if (s.status_atual === 'pending') {
      return {
        titulo: `Cancelar a contratação de ${nome}`,
        linhas: ['Esta contratação ainda não foi paga. A cobrança em aberto será cancelada.'],
        podeConfirmar: true,
        rotuloConfirmar: 'Cancelar contratação',
      };
    }
    const linhas = [
      `${nome} continua valendo até ${dataCurta(s.vigencia)}, o fim do ciclo que você já pagou. Não há devolução proporcional.`,
      `A cobrança seguinte será de ${formatarReais(s.valor_proximo_ciclo)}.`,
    ];
    if (s.excedentes.length > 0) {
      linhas.push(
        ...s.excedentes.map(rotuloExcedenteAddon),
        'Nada é apagado, mas novos cadastros ficam bloqueados enquanto o uso passar do limite.'
      );
    }
    return {
      titulo: `Cancelar ${nome}`,
      linhas,
      podeConfirmar: true,
      rotuloConfirmar: 'Cancelar o módulo',
    };
  }
  if (s.tipo === 'reativar') {
    return {
      titulo: `Voltar com ${nome}`,
      linhas: [
        `Você já pagou este módulo até ${dataCurta(s.vigencia)}. Não há nova cobrança agora.`,
        `Ele volta para a renovação: a cobrança seguinte será de ${formatarReais(s.valor_proximo_ciclo)}.`,
      ],
      podeConfirmar: true,
      rotuloConfirmar: 'Reativar o módulo',
    };
  }
  const linhas = [
    s.dias_restantes && s.dias_ciclo
      ? `Você paga agora ${formatarReais(s.valor_agora)}, proporcional aos ${s.dias_restantes} dias que faltam do ciclo atual.`
      : `Você paga agora ${formatarReais(s.valor_agora)}, proporcional ao ciclo atual.`,
    `${nome} vale assim que o pagamento for confirmado, sem mudar a data da sua renovação.`,
    `A partir do próximo ciclo a cobrança é de ${formatarReais(s.valor_proximo_ciclo)}, com o módulo (${formatarReais(s.valor_ciclo_addon)} por ciclo).`,
  ];
  if (s.piso_aplicado) {
    linhas.push('Valor mínimo de cobrança aplicado.');
  }
  return {
    titulo: `Adicionar ${nome}`,
    linhas,
    podeConfirmar: true,
    rotuloConfirmar: 'Continuar para o pagamento',
  };
}
