import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { FileText } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { formatDateBR } from '../../utils/date';

const fmt = (n: number) => Number(n).toLocaleString('pt-BR', { maximumFractionDigits: 3 });

export interface ReservaAtiva {
  id: string;
  quantidade: number;
  quantidade_consumida: number;
  origem: string;
  descricao: string | null;
  data_prevista: string | null;
  lote: string | null;
}

/** Reservas ativas (EST-29) de um produto no depósito: quantidade separada para protocolo/campanha/manejo. */
export function useReservasAtivas(produtoId?: string, depositoId?: string) {
  const { activeTenantId } = useTenant();
  return useQuery({
    queryKey: ['reservas_ativas', activeTenantId, produtoId, depositoId],
    enabled: !!activeTenantId && !!produtoId && !!depositoId,
    staleTime: 15_000,
    queryFn: async (): Promise<ReservaAtiva[]> => {
      const { data, error } = await (supabase as any)
        .from('reservas_estoque')
        .select('id, quantidade, quantidade_consumida, origem, descricao, data_prevista, lote')
        .eq('tenant_id', activeTenantId)
        .eq('produto_id', produtoId)
        .eq('deposito_id', depositoId)
        .eq('status', 'ATIVA')
        .order('created_at');
      if (error) {
        throw error;
      }
      return (data || []).map((r: any) => ({
        ...r,
        quantidade: Number(r.quantidade),
        quantidade_consumida: Number(r.quantidade_consumida),
      }));
    },
  });
}

/** Saldo físico, reservado e disponível do produto no depósito (RPC `rpc_estoque_disponivel`). */
export function useDisponivel(produtoId?: string, depositoId?: string) {
  const { activeTenantId } = useTenant();
  return useQuery({
    queryKey: ['estoque_disponivel', activeTenantId, produtoId, depositoId],
    enabled: !!activeTenantId && !!produtoId && !!depositoId,
    staleTime: 15_000,
    queryFn: async () => {
      const { data, error } = await (supabase as any).rpc('rpc_estoque_disponivel', {
        p_tenant_id: activeTenantId,
        p_produto_id: produtoId,
        p_deposito_id: depositoId,
      });
      if (error) {
        throw error;
      }
      const r = Array.isArray(data) ? data[0] : data;
      return r
        ? {
            saldo: Number(r.saldo),
            reservado: Number(r.reservado),
            disponivel: Number(r.disponivel),
          }
        : null;
    },
  });
}

export const rotuloReserva = (r: ReservaAtiva, unidade = '') =>
  `${r.descricao || r.origem}${r.lote ? ` · lote ${r.lote}` : ''} · restam ${fmt(
    r.quantidade - r.quantidade_consumida
  )}${unidade ? ` ${unidade}` : ''}${r.data_prevista ? ` · previsto ${formatDateBR(r.data_prevista)}` : ''}`;

/** "Reservado 40 ml · disponível 58 ml" — só aparece quando há reserva ativa no produto. */
export const ReservadoDoItem: React.FC<{
  produtoId?: string;
  depositoId?: string;
  unidade: string;
}> = ({ produtoId, depositoId, unidade }) => {
  const { data } = useDisponivel(produtoId, depositoId);
  if (!data || data.reservado <= 0) {
    return null;
  }
  return (
    <span style={{ display: 'block', color: '#b45309', fontWeight: 600 }}>
      Reservado: {fmt(data.reservado)} {unidade} · disponível: {fmt(data.disponivel)} {unidade}
    </span>
  );
};

/** Escolha da reserva que esta saída consome. Só aparece se o produto tem reserva ativa no depósito. */
export const SeletorReservaLinha: React.FC<{
  produtoId?: string;
  depositoId?: string;
  unidade: string;
  value: string;
  onChange: (reservaId: string) => void;
}> = ({ produtoId, depositoId, unidade, value, onChange }) => {
  const { data } = useReservasAtivas(produtoId, depositoId);
  if (!data || data.length === 0) {
    return null;
  }
  return (
    <select
      className="tauze-input"
      style={{ height: '30px', fontSize: '11px', marginTop: '4px' }}
      value={value || ''}
      onChange={(e) => onChange(e.target.value)}
      title="Consome a reserva em vez do saldo livre"
    >
      <option value="">Sem reserva (usa o disponível)</option>
      {data.map((r) => (
        <option key={r.id} value={r.id}>
          Usar reserva: {rotuloReserva(r, unidade)}
        </option>
      ))}
    </select>
  );
};

/**
 * Nº da receita veterinária do manejo. Os produtos marcados "exige receita" só baixam com uma receita
 * cadastrada, válida na data do manejo e com saldo (o servidor confere); aqui o usuário escolhe uma das
 * receitas válidas dos produtos da aplicação ou digita o número.
 */
export const CampoReceituario: React.FC<{
  produtoIds: string[];
  dataManejo: string;
  value: string;
  onChange: (v: string) => void;
}> = ({ produtoIds, dataManejo, value, onChange }) => {
  const { activeTenantId } = useTenant();
  const ids = Array.from(new Set(produtoIds.filter(Boolean))).sort();
  const { data } = useQuery({
    queryKey: ['receitas_do_manejo', activeTenantId, ids.join(','), dataManejo],
    enabled: !!activeTenantId && ids.length > 0,
    staleTime: 15_000,
    queryFn: async () => {
      const [prods, recs] = await Promise.all([
        (supabase as any).from('produtos').select('id, nome, exige_receita').in('id', ids),
        (supabase as any)
          .from('receitas_veterinarias')
          .select(
            'id, numero, produto_id, veterinario, validade, data_emissao, quantidade_autorizada, quantidade_utilizada'
          )
          .eq('tenant_id', activeTenantId)
          .in('produto_id', ids)
          .eq('status', 'ATIVA')
          .lte('data_emissao', dataManejo || '9999-12-31')
          .gte('validade', dataManejo || '1900-01-01')
          .order('validade'),
      ]);
      return { produtos: (prods.data || []) as any[], receitas: (recs.data || []) as any[] };
    },
  });
  const exigem = (data?.produtos || []).filter((p) => p.exige_receita);
  const faltando = exigem.length > 0 && !String(value || '').trim();
  return (
    <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
      <label className="tauze-label">
        <FileText size={14} /> Nº Receituário Agronômico / Veterinário
        {exigem.length > 0 && <span style={{ color: '#dc2626' }}> *</span>}
      </label>
      <input
        className="tauze-input"
        type="text"
        list="receitas-do-manejo"
        placeholder="Ex: REC-12345"
        value={value}
        onChange={(e) => onChange(e.target.value)}
        style={faltando ? { borderColor: '#ef4444' } : undefined}
      />
      <datalist id="receitas-do-manejo">
        {(data?.receitas || []).map((r) => (
          <option key={r.id} value={r.numero}>
            {`${r.veterinario} · válida até ${formatDateBR(r.validade)}${
              r.quantidade_autorizada != null
                ? ` · saldo ${fmt(Number(r.quantidade_autorizada) - Number(r.quantidade_utilizada))}`
                : ''
            }`}
          </option>
        ))}
      </datalist>
      {exigem.length > 0 && (
        <span style={{ fontSize: 11, color: faltando ? '#dc2626' : '#64748b' }}>
          Exige receita veterinária cadastrada: {exigem.map((p) => p.nome).join(', ')}. Cadastre em
          Sanidade, no botão Reservas e receitas.
        </span>
      )}
    </div>
  );
};

/** SAN-12: true quando algum dos produtos exige veterinário (marca o campo com asterisco). */
export function useExigeVeterinario(produtoIds: string[]): boolean {
  const { activeTenantId } = useTenant();
  const ids = Array.from(new Set(produtoIds.filter(Boolean))).sort();
  const { data } = useQuery({
    queryKey: ['produtos_exigem_vet', activeTenantId, ids.join(',')],
    enabled: !!activeTenantId && ids.length > 0,
    staleTime: 30_000,
    queryFn: async () => {
      const { data: rows } = await (supabase as any)
        .from('produtos')
        .select('id, exige_veterinario')
        .in('id', ids);
      return ((rows || []) as Array<{ exige_veterinario?: boolean }>).some(
        (p) => p.exige_veterinario
      );
    },
  });
  return !!data;
}
