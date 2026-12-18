// SAAS-22: o selo da tela "Assinatura & Planos" sai do estado real, não de um texto fixo.
import { calcularTeste } from './trial';
import { normalizarStatusCliente } from './tenantStatus';

export interface EntradaSituacao {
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

export interface SituacaoAssinatura {
  selo: string;
  subtitulo: string;
  tom: 'ok' | 'aviso' | 'erro';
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
