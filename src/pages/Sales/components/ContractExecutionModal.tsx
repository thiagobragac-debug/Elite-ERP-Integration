/**
 * Execução do contrato: entregas (notas de saída vinculadas) abatendo o saldo e fixações
 * parciais de preço. Tudo vem do banco (notas_saida.contrato_id e contratos_fixacoes).
 */
import React, { useCallback, useEffect, useState } from 'react';
import { Layers, Trash2, Plus } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { formatDateBR, getTodayStr } from '../../../utils/date';

interface Props {
  isOpen: boolean;
  onClose: () => void;
  contrato: any | null;
  podeEscrever: boolean;
  podeExcluir: boolean;
}

const num = (v: number, casas = 2) =>
  Number(v || 0).toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });

export const ContractExecutionModal: React.FC<Props> = ({
  isOpen,
  onClose,
  contrato,
  podeEscrever,
  podeExcluir,
}) => {
  const { activeTenantId } = useTenant();
  const [loading, setLoading] = useState(false);
  const [notas, setNotas] = useState<any[]>([]);
  const [fixacoes, setFixacoes] = useState<any[]>([]);
  const [nova, setNova] = useState({ data: getTodayStr(), quantidade: '', preco: '', obs: '' });

  const carregar = useCallback(async () => {
    if (!contrato?.id || !activeTenantId) {
      return;
    }
    setLoading(true);
    const [n, f] = await Promise.all([
      supabase
        .from('notas_saida')
        .select('id, numero_nota, data_emissao, status, valor_total, notas_saida_itens(quantidade, unidade)')
        .eq('tenant_id', activeTenantId)
        .eq('contrato_id', contrato.id)
        .order('data_emissao', { ascending: false }),
      supabase
        .from('contratos_fixacoes')
        .select('id, data_fixacao, quantidade, preco_unitario, observacao')
        .eq('tenant_id', activeTenantId)
        .eq('contrato_id', contrato.id)
        .order('data_fixacao', { ascending: false }),
    ]);
    setNotas(n.data || []);
    setFixacoes(f.data || []);
    setLoading(false);
  }, [contrato?.id, activeTenantId]);

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => {
        void carregar();
      });
    }
  }, [isOpen, carregar]);

  if (!contrato) {
    return null;
  }

  const unidade = String(contrato.objeto?.unidade || contrato.unidade || '');
  const contratado = Number(contrato.objeto?.quantidade || contrato.quantidade || 0);
  const ativas = notas.filter((n) => n.status !== 'canceled');
  // Só somam as linhas na MESMA unidade do contrato (não converte kg em @ sem saber).
  const entregue = ativas.reduce(
    (a, n) =>
      a +
      (n.notas_saida_itens || [])
        .filter((i: any) => !unidade || String(i.unidade || '').toLowerCase() === unidade.toLowerCase())
        .reduce((b: number, i: any) => b + Number(i.quantidade || 0), 0),
    0
  );
  const fixado = fixacoes.reduce((a, f) => a + Number(f.quantidade || 0), 0);
  const precoMedio = fixado > 0 ? fixacoes.reduce((a, f) => a + Number(f.quantidade) * Number(f.preco_unitario), 0) / fixado : 0;
  const aFixar = Math.max(0, contratado - fixado);
  const saldo = Math.max(0, contratado - entregue);
  const pct = contratado > 0 ? Math.min(100, (entregue / contratado) * 100) : 0;
  const mecanismo = contrato.objeto?.mecanismo || contrato.mecanismo_preco || '';
  const aprovado = !contrato.aprovacao || contrato.aprovacao === 'APROVADO';
  const permiteFixar = aprovado && (mecanismo === 'to_fix' || mecanismo === 'exchange');

  const adicionarFixacao = async () => {
    const q = parseFloat(nova.quantidade);
    const p = parseFloat(nova.preco);
    if (!(q > 0) || !(p > 0)) {
      toast.error('Informe quantidade e preço maiores que zero.');
      return;
    }
    const { error } = await supabase.from('contratos_fixacoes').insert({
      tenant_id: activeTenantId,
      contrato_id: contrato.id,
      data_fixacao: nova.data,
      quantidade: q,
      preco_unitario: p,
      observacao: nova.obs.trim() || null,
    });
    if (error) {
      toast.error(`❌ ${error.message}`);
      return;
    }
    toast.success('Fixação registrada.');
    setNova({ data: getTodayStr(), quantidade: '', preco: '', obs: '' });
    void carregar();
  };

  const removerFixacao = async (id: string) => {
    const { data, error } = await supabase.from('contratos_fixacoes').delete().eq('id', id).select('id');
    if (error || !data || data.length === 0) {
      toast.error(error?.message || 'Não foi possível remover (sem permissão).');
      return;
    }
    void carregar();
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => {
        e.preventDefault();
        onClose();
      }}
      title={`Execução do contrato ${contrato.numero_contrato || String(contrato.id).slice(0, 8).toUpperCase()}`}
      subtitle="Entregas pelas notas vinculadas e fixações parciais de preço."
      icon={Layers}
      size="xlarge"
      submitLabel="Fechar"
      loading={loading}
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Entregas</h4>
        </div>
        {contratado > 0 ? (
          <>
            <div style={{ display: 'flex', gap: 24, flexWrap: 'wrap', fontWeight: 700, fontSize: 13 }}>
              <span>Contratado: {num(contratado, 0)} {unidade}</span>
              <span>Entregue: {num(entregue, 0)} {unidade}</span>
              <span>Saldo: {num(saldo, 0)} {unidade}</span>
            </div>
            <div style={{ height: 8, background: 'hsl(var(--border))', borderRadius: 4, margin: '8px 0' }}>
              <div style={{ width: `${pct}%`, height: '100%', background: 'hsl(var(--success))', borderRadius: 4 }} />
            </div>
          </>
        ) : (
          <p style={{ fontSize: 12 }}>Volume do contrato não informado: o saldo não pode ser calculado.</p>
        )}
        {ativas.length === 0 ? (
          <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            Nenhuma nota vinculada. Escolha este contrato ao registrar a nota de saída.
          </p>
        ) : (
          ativas.map((n) => (
            <div key={n.id} style={{ display: 'flex', justifyContent: 'space-between', fontSize: 12, padding: '4px 0' }}>
              <span>
                NF {n.numero_nota} • {formatDateBR(n.data_emissao)}
              </span>
              <span>
                {(n.notas_saida_itens || [])
                  .map((i: any) => `${num(i.quantidade, 0)} ${i.unidade || ''}`)
                  .join(' + ') || 'sem itens (venda de animais)'}
              </span>
            </div>
          ))
        )}
        <small style={{ color: 'hsl(var(--text-muted))' }}>
          Só entram no saldo as linhas na mesma unidade do contrato ({unidade || 'não definida'}).
        </small>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Fixações de preço</h4>
        </div>
        {!aprovado && (
          <p style={{ fontSize: 12, color: 'hsl(var(--danger))', fontWeight: 700 }}>
            Contrato {contrato.aprovacao === 'PENDENTE' ? 'aguardando aprovação' : 'rejeitado'}: não recebe fixações nem notas até ser aprovado.
          </p>
        )}
        {aprovado && !permiteFixar && (
          <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            Este contrato é de preço fixo fechado: não há o que fixar. Fixações valem para contratos &quot;a fixar na
            entrega&quot; ou &quot;referência de bolsa&quot;.
          </p>
        )}
        {contratado > 0 && (
          <div style={{ display: 'flex', gap: 24, flexWrap: 'wrap', fontWeight: 700, fontSize: 13 }}>
            <span>Fixado: {num(fixado, 0)} {unidade}</span>
            <span>A fixar: {num(aFixar, 0)} {unidade}</span>
            <span>Preço médio fixado: {fixado > 0 ? `R$ ${num(precoMedio)}` : '—'}</span>
          </div>
        )}
        {fixacoes.map((f) => (
          <div key={f.id} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', fontSize: 12, padding: '4px 0' }}>
            <span>
              {formatDateBR(f.data_fixacao)} • {num(f.quantidade, 0)} {unidade} a R$ {num(f.preco_unitario)}
              {f.observacao ? ` • ${f.observacao}` : ''}
            </span>
            {podeExcluir && (
              <button type="button" title="Remover fixação" onClick={() => removerFixacao(f.id)} style={{ border: 'none', background: 'transparent', cursor: 'pointer', color: 'hsl(var(--danger))' }}>
                <Trash2 size={14} />
              </button>
            )}
          </div>
        ))}
        {podeEscrever && permiteFixar && (
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr 2fr auto', gap: 8, marginTop: 12, alignItems: 'end' }}>
            <input className="tauze-input" type="date" value={nova.data} onChange={(e) => setNova({ ...nova, data: e.target.value })} />
            <input className="tauze-input" type="number" min="0" step="0.001" placeholder={`Qtd (${unidade})`} value={nova.quantidade} onChange={(e) => setNova({ ...nova, quantidade: e.target.value })} />
            <input className="tauze-input" type="number" min="0" step="0.01" placeholder="Preço (R$)" value={nova.preco} onChange={(e) => setNova({ ...nova, preco: e.target.value })} />
            <input className="tauze-input" type="text" placeholder="Observação (opcional)" value={nova.obs} onChange={(e) => setNova({ ...nova, obs: e.target.value })} />
            <button type="button" className="glass-btn secondary" onClick={adicionarFixacao}>
              <Plus size={14} /> Fixar
            </button>
          </div>
        )}
      </section>
    </SidePanel>
  );
};
