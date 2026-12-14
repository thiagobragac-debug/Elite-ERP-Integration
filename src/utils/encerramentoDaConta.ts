import { dataCurta, type TextoDaTroca } from './trocaDePlano';

// PCT-02 · SAAS-10 — textos e regras de tela do cancelamento da assinatura, da exportação e do encerramento da conta.
// Quem decide é o servidor (fn_saas_simular_cancelamento, tenant_agendar_exclusao); aqui só se transforma em frase.

export interface ResumoCancelamento {
  plano: string | null;
  ja_cancelado: boolean;
  tem_assinatura_paga: boolean;
  /** Último dia de uso normal (fim do período já pago). */
  acesso_ate: string;
  /** Depois do fim do acesso os dados ficam guardados, no mínimo, até esta data. */
  dados_guardados_ate: string;
  faturas_pendentes: number;
  tem_recorrencia_no_gateway: boolean;
}

export interface SituacaoDaConta {
  status: string | null;
  plano: string | null;
  settings: Record<string, unknown> | null;
  exclusao_agendada_para: string | null;
}

export type EstadoDaConta =
  | 'trial' // teste grátis: não há assinatura para cancelar
  | 'ativa' // assinatura paga e em dia
  | 'cancelando' // cancelou, ainda dentro do período pago
  | 'cancelada' // acabou o período: só consulta e exportação
  | 'exclusao_agendada';

export function estadoDaConta(s: SituacaoDaConta | null): EstadoDaConta {
  if (!s) {
    return 'ativa';
  }
  if (s.exclusao_agendada_para) {
    return 'exclusao_agendada';
  }
  if (String(s.status ?? '').toLowerCase() === 'cancelado') {
    return 'cancelada';
  }
  if (s.settings?.acesso_ate) {
    return 'cancelando';
  }
  if (
    String(s.plano ?? '')
      .toLowerCase()
      .includes('trial')
  ) {
    return 'trial';
  }
  return 'ativa';
}

/** Confirmação do cancelamento: até quando vale, o que acontece depois e por quanto tempo os dados ficam. */
export function textoDoCancelamento(r: ResumoCancelamento): TextoDaTroca {
  if (!r.tem_assinatura_paga) {
    return {
      titulo: 'Não há assinatura para cancelar',
      linhas: ['Sua conta está em teste grátis ou sem plano pago.'],
      podeConfirmar: false,
      rotuloConfirmar: '',
    };
  }
  if (r.ja_cancelado) {
    return {
      titulo: 'A assinatura já está cancelada',
      linhas: [`Você usa o sistema normalmente até ${dataCurta(r.acesso_ate)}.`],
      podeConfirmar: false,
      rotuloConfirmar: '',
    };
  }
  const linhas = [
    `Você continua usando o sistema normalmente até ${dataCurta(r.acesso_ate)}, o fim do período que já pagou. Não há devolução proporcional.`,
    'Depois dessa data a conta fica só para consulta e para baixar seus dados; não dá mais para lançar nada novo.',
    `Seus dados ficam guardados por, no mínimo, 90 dias depois do fim do acesso (até ${dataCurta(r.dados_guardados_ate)}). Nesse prazo você pode exportar tudo ou voltar a assinar.`,
  ];
  if (r.faturas_pendentes > 0) {
    linhas.push(
      `${r.faturas_pendentes === 1 ? 'A cobrança em aberto será cancelada' : `As ${r.faturas_pendentes} cobranças em aberto serão canceladas`}. Nenhuma cobrança nova será feita.`
    );
  }
  return {
    titulo: 'Cancelar a assinatura',
    linhas,
    podeConfirmar: true,
    rotuloConfirmar: 'Cancelar a assinatura',
  };
}

/** O nome digitado confere com o da empresa? (sem diferenciar maiúsculas e espaços nas pontas) */
export function nomeConfere(digitado: string, nomeEmpresa: string | null | undefined): boolean {
  const a = digitado.trim().toLowerCase();
  return (
    a.length > 0 &&
    a ===
      String(nomeEmpresa ?? '')
        .trim()
        .toLowerCase()
  );
}

export function tamanhoLegivel(bytes: number): string {
  if (bytes < 1024 * 1024) {
    return `${Math.max(1, Math.round(bytes / 1024))} KB`;
  }
  return `${(bytes / (1024 * 1024)).toFixed(1).replace('.', ',')} MB`;
}
