// PCT-01 · chamadas do navegador às Edge Functions de cobrança. O navegador nunca vê chave de gateway
// nem número de cartão: pede a cobrança e recebe Pix / boleto / link hospedado.
import { supabase } from '../lib/supabase';

export type FormaPagamento = 'pix' | 'boleto' | 'cartao';

export interface DadosPagamento {
  type: FormaPagamento;
  gateway?: string;
  pixCode?: string;
  qrCodeBase64?: string;
  boletoBarcode?: string;
  boletoPdf?: string;
  /** Página hospedada do gateway (cartão): é lá que o cliente digita o cartão. */
  checkoutUrl?: string;
}

export const ROTULO_FORMA: Record<FormaPagamento, string> = {
  pix: 'Pix',
  boleto: 'Boleto',
  cartao: 'Cartão de crédito',
};

/** A Edge Function responde `{ error: "mensagem em português" }`; o SDK esconde isso atrás de um erro genérico. */
export async function mensagemDoErro(error: unknown, padrao: string): Promise<string> {
  const contexto = (error as { context?: unknown } | null)?.context;
  if (contexto && typeof (contexto as Response).json === 'function') {
    try {
      const corpo = await (contexto as Response).clone().json();
      if (typeof corpo?.error === 'string' && corpo.error) return corpo.error;
    } catch {
      /* corpo não era JSON */
    }
  }
  return padrao;
}

async function invocar(
  funcao: string,
  corpo: Record<string, unknown>,
  padrao: string
): Promise<{ dados: DadosPagamento; faturaId: string | null }> {
  const { data, error } = await supabase.functions.invoke(funcao, { body: corpo });
  if (error) throw new Error(await mensagemDoErro(error, padrao));
  if (data?.error) throw new Error(String(data.error));
  if (!data?.transparent_data) throw new Error(padrao);
  return { dados: data.transparent_data as DadosPagamento, faturaId: data.fatura_id ?? null };
}

/** Troca de plano: gera a cobrança; o plano só muda quando o pagamento for confirmado. */
export const solicitarTrocaDePlano = (tenantId: string, planoId: string, forma: FormaPagamento) =>
  invocar(
    'saas-change-plan',
    { tenant_id: tenantId, new_plan_id: planoId, forma },
    'Não foi possível gerar a cobrança agora. Tente de novo em instantes.'
  );

/** "Pagar agora": reabre o pagamento da MESMA fatura (não cria outra). */
export const pagarFaturaExistente = (invoiceId: string, forma?: FormaPagamento) =>
  invocar(
    'saas-pay-invoice',
    { invoice_id: invoiceId, forma },
    'Não foi possível abrir o pagamento agora. Tente de novo em instantes.'
  );

/** A fatura já tem cobrança no gateway? (então "Pagar agora" só reabre; senão precisa escolher a forma) */
export function faturaTemCobrancaNoGateway(fatura: {
  gateway_payment_ids?: Record<string, string> | null;
}): boolean {
  return Object.keys(fatura.gateway_payment_ids ?? {}).length > 0;
}
