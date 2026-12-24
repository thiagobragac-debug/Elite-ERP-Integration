// SAAS-22: o selo da tela "Assinatura & Planos" sai do estado real, não de um texto fixo.
import { calcularTeste } from './trial';
import { normalizarStatusCliente } from './tenantStatus';

interface EntradaSituacao {
  plano: string | null | undefined;
  status: unknown;
  trialEndsAt?: string | null;
  /** Fim do ciclo pago (ISO), quando o gateway informa. */
  validoAte?: string | null;
  /** Dias de atraso da mensalidade mais antiga em aberto; null/0 = em dia. */
  diasEmAtraso?: number | null;
  /** Último dia de uso normal depois de cancelar a assinatura (settings.acesso_ate); vazio = não cancelou. */
  acessoAte?: string | null;
  agora?: Date;
}

interface SituacaoAssinatura {
  selo: string;
  subtitulo: string;
  tom: 'ok' | 'aviso' | 'erro';
}

interface VigenciaDoPlano {
  /** Dias que faltam; null = sem data conhecida. */
  dias: number | null;
  legenda: string;
}

/**
 * Cartão "Vigência do plano" (UX-26). No teste grátis vale o fim do teste, não o vencimento da primeira cobrança; e
 * cobrança cancelada ou estornada nunca serve de data.
 */
export function vigenciaDoPlano(e: {
  plano: string | null | undefined;
  trialEndsAt?: string | null;
  validoAte?: string | null;
  faturas?: { status?: string | null; due_date?: string | null }[] | null;
  agora?: Date;
}): VigenciaDoPlano {
  const agora = e.agora ?? new Date();
  const teste = calcularTeste(e.plano, e.trialEndsAt, agora);
  if (teste.isTrial && teste.trialDaysLeft !== null) {
    return {
      dias: teste.trialDaysLeft,
      legenda: teste.isTrialExpired ? 'Teste grátis encerrado' : 'Até o fim do teste grátis',
    };
  }
  const emAberto = (e.faturas ?? []).find(
    (f) => f.due_date && (f.status === 'pendente' || f.status === 'atrasado')
  );
  const fim = e.validoAte || emAberto?.due_date;
  const ms = fim ? new Date(fim).getTime() : NaN;
  if (Number.isNaN(ms)) {
    return { dias: null, legenda: 'Sem data de renovação' };
  }
  return {
    dias: Math.max(0, Math.ceil((ms - agora.getTime()) / 86400000)),
    legenda: 'Até a renovação',
  };
}

const fmt = (iso: string) => new Date(iso).toLocaleDateString('pt-BR', { timeZone: 'UTC' });

export function situacaoDaAssinatura(e: EntradaSituacao): SituacaoAssinatura {
  const status = normalizarStatusCliente(e.status);
  if (status === 'cancelado') {
    return { selo: 'Cancelada', subtitulo: 'Assinatura encerrada', tom: 'erro' };
  }
  if (status === 'suspenso') {
    return { selo: 'Suspensa', subtitulo: 'Acesso suspenso: regularize para voltar', tom: 'erro' };
  }
  if (status === 'somente_leitura') {
    return {
      selo: 'Somente consulta',
      subtitulo: 'Você pode ver os dados, mas não lançar até regularizar',
      tom: 'erro',
    };
  }
  // Cancelou, mas ainda está dentro do período pago: não dizer "Assinatura ativa"
  if (e.acessoAte) {
    return {
      selo: `Cancelada — acesso até ${fmt(e.acessoAte)}`,
      subtitulo: 'Assinatura cancelada',
      tom: 'aviso',
    };
  }
  const teste = calcularTeste(e.plano, e.trialEndsAt ?? null, e.agora);
  if (teste.isTrial) {
    if (teste.isTrialExpired) {
      return {
        selo: 'Teste grátis encerrado',
        subtitulo: 'Escolha um plano para continuar',
        tom: 'erro',
      };
    }
    return {
      selo: e.trialEndsAt ? `Teste grátis — termina em ${fmt(e.trialEndsAt)}` : 'Teste grátis',
      subtitulo: 'Período de teste',
      tom: 'aviso',
    };
  }
  if ((e.diasEmAtraso ?? 0) > 0) {
    const n = e.diasEmAtraso as number;
    return {
      selo: `Pagamento em atraso há ${n} ${n === 1 ? 'dia' : 'dias'}`,
      subtitulo: 'Pague a fatura em aberto para evitar o bloqueio',
      tom: 'erro',
    };
  }
  if (e.validoAte) {
    return {
      selo: `Em dia — renova em ${fmt(e.validoAte)}`,
      subtitulo: 'Assinatura ativa',
      tom: 'ok',
    };
  }
  return { selo: 'Em dia', subtitulo: 'Assinatura ativa', tom: 'ok' };
}
