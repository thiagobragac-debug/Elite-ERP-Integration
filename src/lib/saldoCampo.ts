/**
 * Saldo por depósito e última leitura do medidor sem sinal (UX-03).
 * Com rede, consulta o servidor e guarda a cópia no aparelho; sem rede (ou com o servidor fora),
 * devolve a última cópia com a data em que foi guardada, para a tela avisar "dados de dd/mm hh:mm".
 * O saldo guardado NÃO desconta o que ainda está na fila deste aparelho: a baixa de verdade é
 * conferida pelo servidor quando a fila sobe (saldo negativo é recusado lá).
 */
import { supabase } from './supabase';
import { cacheGet, cacheSet } from './offlineCache';
import { chaveListaCampo } from './listaComCache';
import { lerComSinal, semSinalAgora } from './conexao';

interface SaldoGuardado {
  produto_id: string;
  saldo: number;
  /** ISO de quando este saldo foi lido do servidor */
  em: string;
}

export const chaveSaldoDeposito = (tenantId: string, depositoId: string) =>
  chaveListaCampo('saldo_deposito', tenantId, depositoId);

/** Mesma consulta da tela: quantas unidades de cada produto há no depósito. */
async function consultar(tenantId: string, depositoId: string, produtoIds: string[]) {
  const { data, error } = await (supabase as any).rpc('get_saldo_insumos_deposito', {
    p_tenant_id: tenantId,
    p_deposito_id: depositoId,
    p_produto_ids: produtoIds,
  });
  return { data: Array.isArray(data) ? (data as any[]) : null, error };
}

async function guardar(tenantId: string, depositoId: string, linhas: any[]) {
  const antigo = (await cacheGet<SaldoGuardado[]>(chaveSaldoDeposito(tenantId, depositoId)))?.data;
  const agora = new Date().toISOString();
  const porProduto = new Map<string, SaldoGuardado>((antigo ?? []).map((r) => [r.produto_id, r]));
  linhas.forEach((r) =>
    porProduto.set(r.produto_id, {
      produto_id: r.produto_id,
      saldo: Number(r.saldo) || 0,
      em: agora,
    })
  );
  await cacheSet(chaveSaldoDeposito(tenantId, depositoId), [...porProduto.values()]);
}

interface SaldosLidos {
  /** produto_id → saldo na unidade do produto */
  saldos: Record<string, number>;
  /** quando o saldo mais antigo usado foi lido; null = tudo veio do servidor agora */
  salvoEm: string | null;
}

/** Saldos de alguns produtos num depósito, com reserva no aparelho. */
export async function saldosDoDeposito(
  tenantId: string,
  depositoId: string,
  produtoIds: string[]
): Promise<SaldosLidos> {
  if (!semSinalAgora()) {
    try {
      const { data, error } = await lerComSinal(() => consultar(tenantId, depositoId, produtoIds));
      if (!error && data) {
        void guardar(tenantId, depositoId, data);
        const saldos: Record<string, number> = {};
        data.forEach((r) => (saldos[r.produto_id] = Number(r.saldo) || 0));
        return { saldos, salvoEm: null };
      }
    } catch {
      /* cai na cópia do aparelho */
    }
  }
  const copia = (await cacheGet<SaldoGuardado[]>(chaveSaldoDeposito(tenantId, depositoId)))?.data;
  const saldos: Record<string, number> = {};
  let salvoEm: string | null = null;
  (copia ?? [])
    .filter((r) => produtoIds.includes(r.produto_id))
    .forEach((r) => {
      saldos[r.produto_id] = r.saldo;
      if (!salvoEm || r.em < salvoEm) {
        salvoEm = r.em;
      }
    });
  return { saldos, salvoEm };
}

/** Preparo do campo: guarda o saldo de todos os produtos do carrinho em cada depósito. */
export async function guardarSaldosDosDepositos(
  tenantId: string,
  depositoIds: string[],
  produtoIds: string[],
  /** Lança um erro quando o preparo deve parar (saiu da conta, caiu o sinal). */
  conferir: () => void = () => {}
): Promise<{ depositos: number; linhas: number }> {
  let depositos = 0;
  let linhas = 0;
  for (const dep of depositoIds) {
    for (let i = 0; i < produtoIds.length; i += 200) {
      // eslint-disable-next-line no-await-in-loop
      const { data, error } = await consultar(tenantId, dep, produtoIds.slice(i, i + 200));
      if (error || !data) {
        throw error ?? new Error('sem resposta do servidor');
      }
      conferir();
      // eslint-disable-next-line no-await-in-loop
      await guardar(tenantId, dep, data);
      linhas += data.length;
    }
    depositos += 1;
  }
  return { depositos, linhas };
}

/** Histórico de abastecimento da máquina (a última leitura do medidor é a 1ª linha). */
export const chaveHistoricoAbastecimento = (tenantId: string, maquinaId: string) =>
  chaveListaCampo('abastecimento_historico', tenantId, maquinaId);

export function buscarHistoricoAbastecimento(maquinaId: string) {
  return supabase
    .from('abastecimentos')
    .select('id, data, valor_medidor, litros, tanque_cheio, created_at, responsavel')
    .eq('maquina_id', maquinaId)
    .order('data', { ascending: false })
    .order('created_at', { ascending: false })
    .limit(300);
}
