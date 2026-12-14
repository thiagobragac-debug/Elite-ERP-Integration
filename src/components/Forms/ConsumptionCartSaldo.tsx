import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { formatDateBR } from '../../utils/date';

export interface LoteComSaldo {
  lote: string;
  validade: string | null;
  quantidade: number;
  dias_para_vencer: number | null;
}

const fmt = (n: number) => Number(n).toLocaleString('pt-BR', { maximumFractionDigits: 3 });

/** Saldo do produto no depósito e os lotes que o compõem (derivados do razão). */
export function useSaldoELotes(produtoId?: string, depositoId?: string) {
  const { activeTenantId } = useTenant();
  return useQuery({
    queryKey: ['carrinho_saldo_lotes', activeTenantId, produtoId, depositoId],
    enabled: !!activeTenantId && !!produtoId && !!depositoId,
    staleTime: 15_000,
    queryFn: async () => {
      const [saldo, lotes] = await Promise.all([
        supabase
          .from('saldos_estoque')
          .select('quantidade')
          .eq('tenant_id', activeTenantId)
          .eq('produto_id', produtoId)
          .eq('deposito_id', depositoId),
        supabase.rpc('get_lotes_estoque', {
          p_tenant_id: activeTenantId,
          p_fazenda_id: null,
          p_produto_id: produtoId,
        }),
      ]);
      if (saldo.error) {
        throw saldo.error;
      }
      const total = (saldo.data || []).reduce(
        (a: number, r: any) => a + Number(r.quantidade || 0),
        0
      );
      const doDeposito: LoteComSaldo[] = ((lotes.data || []) as any[])
        .filter((l) => l.deposito_id === depositoId)
        .map((l) => ({
          lote: l.lote,
          validade: l.validade,
          quantidade: Number(l.quantidade),
          dias_para_vencer: l.dias_para_vencer,
        }));
      return { saldo: total, lotes: doDeposito };
    },
  });
}

/** "Saldo: 2.000 ml" — e avisa quando a quantidade pedida passa do saldo. */
export const SaldoDoItem: React.FC<{
  produtoId?: string;
  depositoId?: string;
  unidade: string;
  quantidade: number;
}> = ({ produtoId, depositoId, unidade, quantidade }) => {
  const { data, isLoading, isError } = useSaldoELotes(produtoId, depositoId);
  if (!depositoId) {
    return <span>Escolha o depósito para ver o saldo.</span>;
  }
  if (isLoading) {
    return <span>Saldo: consultando...</span>;
  }
  if (isError || !data) {
    return <span>Saldo indisponível.</span>;
  }
  const acima = quantidade > data.saldo;
  return (
    <span style={{ color: acima ? '#dc2626' : undefined, fontWeight: acima ? 700 : undefined }}>
      Saldo: {fmt(data.saldo)} {unidade}
      {acima ? ' — quantidade acima do saldo' : ''}
    </span>
  );
};

/**
 * Lote da ENTRADA: texto livre (lote novo), mas com os lotes que já existem no depósito como
 * sugestão — digitar "L-01" e "L01" criava dois lotes do mesmo produto.
 */
export const CampoLoteEntrada: React.FC<{
  produtoId?: string;
  depositoId?: string;
  value: string;
  onChange: (lote: string) => void;
  listaId: string;
  /** Produto que controla lote: lote e validade são obrigatórios na entrada. */
  obrigatorio?: boolean;
}> = ({ produtoId, depositoId, value, onChange, listaId, obrigatorio }) => {
  const { data } = useSaldoELotes(produtoId, depositoId);
  const lotes = data?.lotes || [];
  return (
    <>
      <input
        type="text"
        className="tauze-input"
        style={{ height: '36px', ...(obrigatorio && !value ? { borderColor: '#ef4444' } : {}) }}
        list={listaId}
        value={value}
        onChange={(e) => onChange(e.target.value)}
        placeholder={
          obrigatorio ? 'Lote obrigatório' : lotes.length ? 'Novo ou existente' : 'Ex: L123'
        }
      />
      <datalist id={listaId}>
        {lotes.map((l) => (
          <option key={l.lote} value={l.lote}>
            {fmt(l.quantidade)} em estoque{l.validade ? ` · vence ${formatDateBR(l.validade)}` : ''}
          </option>
        ))}
      </datalist>
    </>
  );
};

/** Escolha do lote que sai. Vazio = automático (sem lote primeiro, depois o que vence antes). */
export const SeletorLoteSaida: React.FC<{
  produtoId?: string;
  depositoId?: string;
  value: string;
  /** Quantidade pedida: acima do saldo do lote escolhido, o campo fica vermelho. */
  quantidade?: number;
  onChange: (lote: string, validade: string) => void;
}> = ({ produtoId, depositoId, value, quantidade = 0, onChange }) => {
  const { data, isLoading } = useSaldoELotes(produtoId, depositoId);
  const lotes = data?.lotes || [];
  const desabilitado = !produtoId || !depositoId;
  const escolhido = value ? lotes.find((l) => l.lote === value) : undefined;
  const acimaDoLote = !!escolhido && quantidade > escolhido.quantidade + 0.0001;

  return (
    <select
      className={acimaDoLote ? 'tauze-input tauze-input-error' : 'tauze-input'}
      style={{
        height: '36px',
        fontSize: '12px',
        ...(acimaDoLote ? { color: '#dc2626', fontWeight: 700 } : {}),
      }}
      title={
        acimaDoLote
          ? `O lote ${escolhido.lote} tem ${fmt(escolhido.quantidade)}. Escolha outro lote ou deixe em automático.`
          : undefined
      }
      disabled={desabilitado}
      value={value || ''}
      onChange={(e) => {
        const escolhido = lotes.find((l) => l.lote === e.target.value);
        onChange(e.target.value, escolhido?.validade || '');
      }}
    >
      <option value="">
        {isLoading ? 'Carregando lotes...' : lotes.length ? 'Automático' : 'Sem lote'}
      </option>
      {lotes.map((l) => {
        const vencido = l.dias_para_vencer !== null && l.dias_para_vencer < 0;
        return (
          <option key={l.lote} value={l.lote}>
            {l.lote} · {fmt(l.quantidade)}
            {l.validade ? ` · vence ${formatDateBR(l.validade)}` : ''}
            {vencido ? ' · VENCIDO' : ''}
          </option>
        );
      })}
    </select>
  );
};
