import { supabase } from './supabase';
import { classifyError } from './offlineJobs';
import { guardarTratoNutricao } from './offlineJobHandlers';
import { traduzErroEstoque } from './estoqueErros';

const hashTexto = (s: string): string => {
  let h = 5381;
  for (let i = 0; i < s.length; i++) {
    h = ((h << 5) + h + s.charCodeAt(i)) | 0;
  }
  return (h >>> 0).toString(36);
};

export interface ResultadoDoTrato {
  duplicado?: boolean;
  tratos?: string[];
  /** Guardado no aparelho, à espera de sinal. */
  queued?: boolean;
  aviso_duplicado?: { lote_id: string; numero_trato: number }[];
}

export const mensagemErroTrato = (err: any): string => {
  const msg: string = err?.message || String(err || '');
  if (msg.includes('NEGATIVE_STOCK_PREVENTION')) {
    const m = msg.match(/Saldo atual:\s*([\d.,-]+).*Quantidade solicitada:\s*([\d.,-]+)/);
    return m
      ? `Estoque insuficiente no depósito selecionado (saldo ${m[1]}, necessário ${m[2]}). Ajuste a quantidade ou escolha outro depósito.`
      : 'Estoque insuficiente no depósito selecionado.';
  }
  // Saldo na data, mês fechado, insumo vencido, depósito em contagem...: tira o código técnico.
  return traduzErroEstoque(msg);
};

/**
 * Lança o trato (baixa o estoque junto), pela planilha da Nutrição ou pelo Campo. `tentativa` é uma por
 * lançamento: com o conteúdo do trato vira a chave que impede baixar o estoque duas vezes, também quando a
 * rede cai depois de gravar. Sem rede, guarda no aparelho com a mesma chave. Lança o erro do servidor.
 */
export async function enviarTrato(
  payloads: unknown[],
  ctx: {
    tenantId: string;
    fazendaId: string | null;
    tentativa: string;
    /** O servidor barrou o consumo como implausível: devolve se a pessoa quer lançar mesmo assim. */
    confirmarDesvio: (mensagem: string) => Promise<boolean>;
  }
): Promise<ResultadoDoTrato | null> {
  const chave = `${ctx.tentativa}:${hashTexto(JSON.stringify(payloads))}`;
  const guardar = async (sentOnce: boolean, motivo: string): Promise<ResultadoDoTrato> => {
    await guardarTratoNutricao(payloads, {
      tenantId: ctx.tenantId,
      fazendaId: ctx.fazendaId,
      chave,
      sentOnce,
      motivo,
    });
    return { queued: true };
  };

  // Aparelho sabidamente sem rede: guarda direto, sem esperar o envio falhar.
  if (typeof navigator !== 'undefined' && !navigator.onLine) {
    return guardar(false, 'Sem conexão');
  }

  // RPC transacional (ACID): tudo ou nada.
  const enviar = (itens: unknown[]) =>
    (supabase as any).rpc('apply_nutrition_feed', {
      p_payload: itens,
      p_tenant_id: ctx.tenantId,
      p_fazenda_id: ctx.fazendaId,
      p_idempotency_key: chave,
    });
  let { data, error, status } = await enviar(payloads);

  // BOV-B-16: o servidor barra consumo implausível (% do peso vivo); com confirmação, grava o desvio.
  if (
    error &&
    String(error.message).includes('confirme o desvio') &&
    (await ctx.confirmarDesvio(error.message))
  ) {
    ({ data, error, status } = await enviar(
      payloads.map((p) => ({ ...(p as object), confirmar_desvio: true, confirmar_ms: true }))
    ));
  }

  if (error) {
    // Rede ou sessão: não perde o trato; a chave de idempotência impede baixar o estoque 2x.
    if (classifyError(error, status) !== 'rejected') {
      return guardar(true, 'Sem conexão com o servidor');
    }
    throw error;
  }
  return data as ResultadoDoTrato | null;
}
