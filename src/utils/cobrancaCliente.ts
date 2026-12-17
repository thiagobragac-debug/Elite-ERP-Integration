// PCT-01 · chamadas do navegador às Edge Functions de cobrança. O navegador nunca vê chave de gateway
// nem guarda número de cartão: pede a cobrança e recebe Pix / boleto, ou o formulário de cartão (que gera um
// token direto com o Pagar.me). Nada leva o cliente para fora do site.
import { supabase } from '../lib/supabase';
import type { AcaoAddon, SimulacaoAddon, TipoAddon } from './addons';
import type { ResumoCancelamento } from './encerramentoDaConta';
import type { Excedente, SimulacaoTroca, TipoTroca } from './trocaDePlano';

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
      if (typeof corpo?.error === 'string' && corpo.error) {
        return corpo.error;
      }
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
  if (error) {
    throw new Error(await mensagemDoErro(error, padrao));
  }
  if (data?.error) {
    throw new Error(String(data.error));
  }
  if (!data?.transparent_data) {
    throw new Error(padrao);
  }
  return { dados: data.transparent_data as DadosPagamento, faturaId: data.fatura_id ?? null };
}

/** Erro da troca de plano; em 409 por uso acima do limite traz a lista do que reduzir. */
export class ErroTrocaDePlano extends Error {
  excedentes: Excedente[];
  constructor(mensagem: string, excedentes: Excedente[] = []) {
    super(mensagem);
    this.name = 'ErroTrocaDePlano';
    this.excedentes = excedentes;
  }
}

async function corpoDoErro(
  error: unknown
): Promise<{ error?: string; excedentes?: Excedente[] } | null> {
  const contexto = (error as { context?: unknown } | null)?.context;
  if (contexto && typeof (contexto as Response).json === 'function') {
    try {
      return await (contexto as Response).clone().json();
    } catch {
      /* corpo não era JSON */
    }
  }
  return null;
}

const PADRAO_TROCA =
  'Não foi possível concluir a troca de plano agora. Tente de novo em instantes.';

/** Antes de confirmar: o que muda, quanto custa e o que passa do limite (nada é gravado). */
export async function simularTrocaDePlano(
  tenantId: string,
  planoId: string,
  cupom?: string
): Promise<SimulacaoTroca> {
  const { data, error } = await supabase.functions.invoke('saas-change-plan', {
    body: {
      tenant_id: tenantId,
      new_plan_id: planoId,
      dry_run: true,
      ...(cupom?.trim() ? { cupom: cupom.trim() } : {}),
    },
  });
  if (error) {
    throw new ErroTrocaDePlano(await mensagemDoErro(error, PADRAO_TROCA));
  }
  if (data?.error) {
    throw new ErroTrocaDePlano(String(data.error));
  }
  if (!data?.tipo) {
    throw new ErroTrocaDePlano(PADRAO_TROCA);
  }
  return data as SimulacaoTroca;
}

export interface ResultadoTroca {
  tipo: TipoTroca;
  mensagem: string;
  vigencia: string | null;
  /** Só upgrade e início de ciclo: a cobrança a pagar. Downgrade e 'manter' não cobram. */
  dados: DadosPagamento | null;
  faturaId: string | null;
}

/**
 * Troca de plano (SAAS-09): upgrade gera a cobrança da diferença; downgrade só agenda para o fim do ciclo.
 * O plano só muda quando o pagamento for confirmado (upgrade) ou na virada do ciclo (downgrade).
 */
export async function confirmarTrocaDePlano(
  tenantId: string,
  planoId: string,
  forma?: FormaPagamento,
  cupom?: string
): Promise<ResultadoTroca> {
  const { data, error } = await supabase.functions.invoke('saas-change-plan', {
    body: {
      tenant_id: tenantId,
      new_plan_id: planoId,
      forma,
      ...(cupom?.trim() ? { cupom: cupom.trim() } : {}),
    },
  });
  if (error) {
    const corpo = await corpoDoErro(error);
    throw new ErroTrocaDePlano(corpo?.error || PADRAO_TROCA, corpo?.excedentes ?? []);
  }
  if (data?.error) {
    throw new ErroTrocaDePlano(String(data.error), data.excedentes ?? []);
  }
  return {
    tipo: data?.tipo,
    mensagem: String(data?.message ?? ''),
    vigencia: data?.vigencia ?? null,
    dados: (data?.transparent_data as DadosPagamento) ?? null,
    faturaId: data?.fatura_id ?? null,
  };
}

const PADRAO_ADDON = 'Não foi possível concluir agora. Tente de novo em instantes.';

/** Antes de confirmar: valor proporcional, vigência e (no cancelamento) o que passa do limite. Nada é gravado. */
export async function simularAddon(
  tenantId: string,
  addonId: string,
  acao: AcaoAddon
): Promise<SimulacaoAddon> {
  const { data, error } = await supabase.functions.invoke('saas-addon-subscribe', {
    body: { tenant_id: tenantId, addon_id: addonId, action: acao, dry_run: true },
  });
  if (error) {
    throw new Error(await mensagemDoErro(error, PADRAO_ADDON));
  }
  if (data?.error) {
    throw new Error(String(data.error));
  }
  if (!data?.tipo) {
    throw new Error(PADRAO_ADDON);
  }
  return data as SimulacaoAddon;
}

export interface ResultadoAddon {
  acao: AcaoAddon;
  tipo: TipoAddon | null;
  mensagem: string;
  vigencia: string | null;
  /** Só "contratar": a cobrança a pagar. Reativar e cancelar não cobram. */
  dados: DadosPagamento | null;
  faturaId: string | null;
}

/**
 * Módulos extras (SAAS-08): contratar gera a cobrança proporcional (o módulo só vale quando o pagamento é confirmado);
 * cancelar mantém o módulo até o fim do ciclo já pago.
 */
export async function confirmarAddon(
  tenantId: string,
  addonId: string,
  acao: AcaoAddon,
  forma?: FormaPagamento
): Promise<ResultadoAddon> {
  const { data, error } = await supabase.functions.invoke('saas-addon-subscribe', {
    body: { tenant_id: tenantId, addon_id: addonId, action: acao, forma },
  });
  if (error) {
    throw new Error(await mensagemDoErro(error, PADRAO_ADDON));
  }
  if (data?.error) {
    throw new Error(String(data.error));
  }
  return {
    acao,
    tipo: data?.tipo ?? null,
    mensagem: String(data?.message ?? ''),
    vigencia: data?.vigencia ?? null,
    dados: (data?.transparent_data as DadosPagamento) ?? null,
    faturaId: data?.fatura_id ?? null,
  };
}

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

/**
 * Meios de pagamento que o dono deixou ligados no painel (Pix, boleto, cartão). Se a consulta falhar, devolve todos:
 * esconder um botão nunca é a trava (a Edge Function recusa o meio desligado), então na dúvida o cliente vê tudo.
 */
export async function formasHabilitadas(): Promise<Record<FormaPagamento, boolean>> {
  const todas = { pix: true, boleto: true, cartao: true };
  try {
    const { data, error } = await supabase.rpc('fn_formas_pagamento_habilitadas');
    if (error || !data || typeof data !== 'object') {
      return todas;
    }
    const d = data as Record<string, unknown>;
    return { pix: d.pix !== false, boleto: d.boleto !== false, cartao: d.cartao !== false };
  } catch {
    return todas;
  }
}

const PADRAO_CANCELAR = 'Não foi possível cancelar agora. Tente de novo em instantes.';

/** SAAS-10 — antes de cancelar: até quando o acesso vale e por quanto tempo os dados ficam (nada é gravado). */
export async function simularCancelamento(tenantId: string): Promise<ResumoCancelamento> {
  const { data, error } = await supabase.functions.invoke('saas-cancel-subscription', {
    body: { tenant_id: tenantId, dry_run: true },
  });
  if (error) {
    throw new Error(await mensagemDoErro(error, PADRAO_CANCELAR));
  }
  if (data?.error) {
    throw new Error(String(data.error));
  }
  if (!data?.acesso_ate) {
    throw new Error(PADRAO_CANCELAR);
  }
  return data as ResumoCancelamento;
}

/** SAAS-10 — cancela a assinatura: o acesso segue até o fim do período pago. */
export async function cancelarAssinatura(tenantId: string): Promise<ResumoCancelamento> {
  const { data, error } = await supabase.functions.invoke('saas-cancel-subscription', {
    body: { tenant_id: tenantId },
  });
  if (error) {
    throw new Error(await mensagemDoErro(error, PADRAO_CANCELAR));
  }
  if (data?.error) {
    throw new Error(String(data.error));
  }
  return data as ResumoCancelamento;
}

export interface ExportacaoPronta {
  url: string;
  expira_em: string;
  tabelas: number;
  linhas: number;
  tamanho_bytes: number;
  tabelas_com_erro?: string[];
}

const PADRAO_EXPORTAR = 'Não foi possível gerar a exportação agora. Tente de novo em instantes.';

/** SAAS-10 — "Exportar todos os meus dados": ZIP com um CSV por tabela e link válido por 24 h. */
export async function exportarTodosOsDados(tenantId: string): Promise<ExportacaoPronta> {
  const { data, error } = await supabase.functions.invoke('tenant-export', {
    body: { tenant_id: tenantId },
  });
  if (error) {
    throw new Error(await mensagemDoErro(error, PADRAO_EXPORTAR));
  }
  if (data?.error) {
    throw new Error(String(data.error));
  }
  if (!data?.url) {
    throw new Error(PADRAO_EXPORTAR);
  }
  return data as ExportacaoPronta;
}
