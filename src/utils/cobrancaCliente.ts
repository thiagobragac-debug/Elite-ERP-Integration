// PCT-01 · chamadas do navegador às Edge Functions de cobrança. O navegador nunca vê chave de gateway
// nem guarda número de cartão: pede a cobrança e recebe Pix / boleto, ou o formulário de cartão (que gera um
// token direto com o Pagar.me). Nada leva o cliente para fora do site.
import { supabase } from '../lib/supabase';

export type FormaPagamento = 'pix' | 'boleto' | 'cartao';

export interface DadosPagamento {
  type: FormaPagamento;
  gateway?: string;
  pixCode?: string;
  qrCodeBase64?: string;
  boletoBarcode?: string;
  boletoPdf?: string;
  /** Só faturas antigas (função anterior) ainda podem ter link externo; a tela nova nunca o abre. */
  checkoutUrl?: string;
  /** Cartão: a tela mostra o formulário e troca os dados por um token direto com o Pagar.me. */
  requerCartao?: boolean;
  chavePublica?: string;
  /** Cartão: resultado imediato da cobrança (a confirmação final vem pelo webhook). */
  situacao?: 'processando' | 'pago';
}

export interface EnderecoDigitado {
  cep: string;
  rua: string;
  numero: string;
  bairro: string;
  cidade: string;
  uf: string;
}

/** Preenche rua/bairro/cidade/UF a partir do CEP (ViaCEP, consulta pública). Null se não achar. */
export async function buscarCep(
  cep: string
): Promise<Pick<EnderecoDigitado, 'rua' | 'bairro' | 'cidade' | 'uf'> | null> {
  const d = cep.replace(/\D/g, '');
  if (d.length !== 8) {
    return null;
  }
  try {
    const res = await fetch(`https://viacep.com.br/ws/${d}/json/`);
    const j = await res.json();
    if (!res.ok || j?.erro) {
      return null;
    }
    return {
      rua: String(j.logradouro ?? ''),
      bairro: String(j.bairro ?? ''),
      cidade: String(j.localidade ?? ''),
      uf: String(j.uf ?? ''),
    };
  } catch {
    return null;
  }
}

export interface DadosCartao {
  numero: string;
  nome: string;
  mes: string;
  ano: string;
  cvv: string;
}

/**
 * Troca os dados do cartão por um token DIRETO com o Pagar.me (chave pública). O número do cartão vai do
 * navegador ao Pagar.me e não passa pelo servidor da Tauze nem fica guardado aqui.
 */
export async function gerarTokenDeCartao(chavePublica: string, c: DadosCartao): Promise<string> {
  const ano = c.ano.replace(/\D/g, '');
  let res: Response;
  try {
    res = await fetch(
      `https://api.pagar.me/core/v5/tokens?appId=${encodeURIComponent(chavePublica)}`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          type: 'card',
          card: {
            number: c.numero.replace(/\D/g, ''),
            holder_name: c.nome.trim(),
            exp_month: Number(c.mes),
            exp_year: Number(ano.length === 2 ? `20${ano}` : ano),
            cvv: c.cvv.replace(/\D/g, ''),
          },
        }),
      }
    );
  } catch {
    throw new Error(
      'Não consegui falar com o processador do cartão. Verifique a internet e tente de novo.'
    );
  }
  const corpo = await res.json().catch(() => ({}));
  if (!res.ok || !corpo?.id) {
    throw new Error('Cartão inválido. Confira número, validade e código de segurança.');
  }
  return String(corpo.id);
}

/** Situação atual da fatura (o webhook é quem marca como paga). */
export async function statusDaFatura(faturaId: string): Promise<string | null> {
  const { data } = await supabase
    .from('saas_invoices')
    .select('status')
    .eq('id', faturaId)
    .maybeSingle();
  return (data as { status?: string } | null)?.status ?? null;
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
export const pagarFaturaExistente = (
  invoiceId: string,
  forma?: FormaPagamento,
  cardToken?: string,
  telefone?: string,
  endereco?: EnderecoDigitado
) =>
  invocar(
    'saas-pay-invoice',
    { invoice_id: invoiceId, forma, card_token: cardToken, telefone, endereco },
    'Não foi possível abrir o pagamento agora. Tente de novo em instantes.'
  );

/** A fatura já tem cobrança no gateway? (então "Pagar agora" só reabre; senão precisa escolher a forma) */
export function faturaTemCobrancaNoGateway(fatura: {
  gateway_payment_ids?: Record<string, string> | null;
}): boolean {
  return Object.keys(fatura.gateway_payment_ids ?? {}).length > 0;
}
