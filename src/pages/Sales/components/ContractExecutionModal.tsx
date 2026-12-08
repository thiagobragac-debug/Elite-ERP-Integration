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
import { formatDateBR, getTodayStr, parseLocalDate } from '../../../utils/date';

interface Props {
  isOpen: boolean;
  onClose: () => void;
  contrato: any | null;
  podeEscrever: boolean;
  podeExcluir: boolean;
}

// kg como base: t = 1000 kg; @ = 15 kg (arroba de carcaça). Outras unidades não convertem.
const KG_POR: Record<string, number> = { kg: 1, t: 1000, ton: 1000, '@': 15, arroba: 15 };
const paraUnidade = (qtd: number, de: string, para: string): number | null => {
  const a = de.trim().toLowerCase();
  const b = para.trim().toLowerCase();
  if (a === b) {
    return qtd;
  }
  return KG_POR[a] && KG_POR[b] ? (qtd * KG_POR[a]) / KG_POR[b] : null;
};

const num = (v: number, casas = 2) =>
  Number(v || 0).toLocaleString('pt-BR', {
    minimumFractionDigits: casas,
    maximumFractionDigits: casas,
  });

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
  const [cron, setCron] = useState<any[]>([]);
  const [novaParc, setNovaParc] = useState({ data: getTodayStr(), valor: '', obs: '' });
  const [nParcelas, setNParcelas] = useState('');
  const [nova, setNova] = useState({ data: getTodayStr(), quantidade: '', preco: '', obs: '' });

  const contratoId: string | undefined = contrato?.id;
  const carregar = useCallback(async () => {
    if (!contratoId || !activeTenantId) {
      return;
    }
    setLoading(true);
    const [n, f, cr] = await Promise.all([
      supabase
        .from('notas_saida')
        .select(
          'id, numero_nota, data_emissao, status, valor_total, notas_saida_itens(quantidade, unidade)'
        )
        .eq('tenant_id', activeTenantId)
        .eq('contrato_id', contratoId)
        .order('data_emissao', { ascending: false }),
      supabase
        .from('contratos_fixacoes')
        .select('id, data_fixacao, quantidade, preco_unitario, observacao')
        .eq('tenant_id', activeTenantId)
        .eq('contrato_id', contratoId)
        .order('data_fixacao', { ascending: false }),
      supabase
        .from('contratos_cronograma')
        .select('id, data_prevista, valor, status, observacao')
        .eq('tenant_id', activeTenantId)
        .eq('contrato_id', contratoId)
        .order('data_prevista', { ascending: true }),
    ]);
    setCron(cr.data || []);
    setNotas(n.data || []);
    setFixacoes(f.data || []);
    setLoading(false);
  }, [contratoId, activeTenantId]);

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
  // Soma na unidade do contrato, convertendo kg/t/@ entre si; unidade sem conversão (sc, cab) fica de fora.
  const entregue = ativas.reduce(
    (a, n) =>
      a +
      (n.notas_saida_itens || []).reduce(
        (b: number, i: any) =>
          b + (paraUnidade(Number(i.quantidade || 0), String(i.unidade || ''), unidade) ?? 0),
        0
      ),
    0
  );
  const fixado = fixacoes.reduce((a, f) => a + Number(f.quantidade || 0), 0);
  const precoMedio =
    fixado > 0
      ? fixacoes.reduce((a, f) => a + Number(f.quantidade) * Number(f.preco_unitario), 0) / fixado
      : 0;
  const aFixar = Math.max(0, contratado - fixado);
  const saldo = Math.max(0, contratado - entregue);
  const pct = contratado > 0 ? Math.min(100, (entregue / contratado) * 100) : 0;
  const mecanismo = contrato.objeto?.mecanismo || contrato.mecanismo_preco || '';
  const aprovado = !contrato.aprovacao || contrato.aprovacao === 'APROVADO';
  const permiteFixar = aprovado && (mecanismo === 'to_fix' || mecanismo === 'exchange');

  const valorContrato = Number(contrato.valor_total || 0);
  const programado = cron.reduce((a, p) => a + Number(p.valor || 0), 0);

  const inserirParcelas = async (
    linhas: { data_prevista: string; valor: number; observacao?: string | null }[]
  ) => {
    const { error } = await supabase
      .from('contratos_cronograma')
      .insert(linhas.map((l) => ({ tenant_id: activeTenantId, contrato_id: contrato.id, ...l })));
    if (error) {
      toast.error(`❌ ${error.message}`);
      return false;
    }
    void carregar();
    return true;
  };

  const adicionarParcela = async () => {
    const v = parseFloat(novaParc.valor);
    if (!(v > 0) || !novaParc.data) {
      toast.error('Informe data e valor maiores que zero.');
      return;
    }
    if (
      await inserirParcelas([
        { data_prevista: novaParc.data, valor: v, observacao: novaParc.obs.trim() || null },
      ])
    ) {
      setNovaParc({ data: getTodayStr(), valor: '', obs: '' });
    }
  };

  const gerarParcelas = async () => {
    const n = parseInt(nParcelas, 10);
    const restante = valorContrato - programado;
    if (!(n >= 1 && n <= 60) || !(restante > 0)) {
      toast.error(
        restante > 0 ? 'Informe de 1 a 60 parcelas.' : 'O contrato não tem valor a programar.'
      );
      return;
    }
    const base = Math.floor((restante / n) * 100) / 100;
    const linhas = Array.from({ length: n }, (_, i) => {
      const d = parseLocalDate(novaParc.data);
      d.setMonth(d.getMonth() + i);
      const iso = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
      const valor = i === n - 1 ? Math.round((restante - base * (n - 1)) * 100) / 100 : base;
      return { data_prevista: iso, valor, observacao: `Parcela ${i + 1}/${n}` };
    });
    if (await inserirParcelas(linhas)) {
      setNParcelas('');
    }
  };

  const alternarParcela = async (p: any) => {
    const { data, error } = await supabase
      .from('contratos_cronograma')
      .update({ status: p.status === 'FATURADA' ? 'PREVISTA' : 'FATURADA' })
      .eq('id', p.id)
      .select('id');
    if (error || !data || data.length === 0) {
      toast.error(error?.message || 'Não foi possível atualizar (sem permissão).');
      return;
    }
    void carregar();
  };

  const removerParcela = async (id: string) => {
    const { data, error } = await supabase
      .from('contratos_cronograma')
      .delete()
      .eq('id', id)
      .select('id');
    if (error || !data || data.length === 0) {
      toast.error(error?.message || 'Não foi possível remover (sem permissão).');
      return;
    }
    void carregar();
  };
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
    const { data, error } = await supabase
      .from('contratos_fixacoes')
      .delete()
      .eq('id', id)
      .select('id');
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
            <div
              style={{ display: 'flex', gap: 24, flexWrap: 'wrap', fontWeight: 700, fontSize: 13 }}
            >
              <span>
                Contratado: {num(contratado, 0)} {unidade}
              </span>
              <span>
                Entregue: {num(entregue, 0)} {unidade}
              </span>
              <span>
                Saldo: {num(saldo, 0)} {unidade}
              </span>
            </div>
            <div
              style={{
                height: 8,
                background: 'hsl(var(--border))',
                borderRadius: 4,
                margin: '8px 0',
              }}
            >
              <div
                style={{
                  width: `${pct}%`,
                  height: '100%',
                  background: 'hsl(var(--success))',
                  borderRadius: 4,
                }}
              />
            </div>
          </>
        ) : (
          <p style={{ fontSize: 12 }}>
            Volume do contrato não informado: o saldo não pode ser calculado.
          </p>
        )}
        {ativas.length === 0 ? (
          <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            Nenhuma nota vinculada. Escolha este contrato ao registrar a nota de saída.
          </p>
        ) : (
          ativas.map((n) => (
            <div
              key={n.id}
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                fontSize: 12,
                padding: '4px 0',
              }}
            >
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
          Entram no saldo as linhas na unidade do contrato ({unidade || 'não definida'}); kg, t e @
          (15 kg) são convertidos entre si.
        </small>
      </section>
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Fixações de preço</h4>
        </div>
        {!aprovado && (
          <p style={{ fontSize: 12, color: 'hsl(var(--danger))', fontWeight: 700 }}>
            Contrato {contrato.aprovacao === 'PENDENTE' ? 'aguardando aprovação' : 'rejeitado'}: não
            recebe fixações nem notas até ser aprovado.
          </p>
        )}
        {aprovado && !permiteFixar && (
          <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            Este contrato é de preço fixo fechado: não há o que fixar. Fixações valem para contratos
            &quot;a fixar na entrega&quot; ou &quot;referência de bolsa&quot;.
          </p>
        )}
        {contratado > 0 && (
          <div
            style={{ display: 'flex', gap: 24, flexWrap: 'wrap', fontWeight: 700, fontSize: 13 }}
          >
            <span>
              Fixado: {num(fixado, 0)} {unidade}
            </span>
            <span>
              A fixar: {num(aFixar, 0)} {unidade}
            </span>
            <span>Preço médio fixado: {fixado > 0 ? `R$ ${num(precoMedio)}` : '—'}</span>
          </div>
        )}
        {fixacoes.map((f) => (
          <div
            key={f.id}
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              fontSize: 12,
              padding: '4px 0',
            }}
          >
            <span>
              {formatDateBR(f.data_fixacao)} • {num(f.quantidade, 0)} {unidade} a R${' '}
              {num(f.preco_unitario)}
              {f.observacao ? ` • ${f.observacao}` : ''}
            </span>
            {podeExcluir && (
              <button
                type="button"
                title="Remover fixação"
                onClick={() => removerFixacao(f.id)}
                style={{
                  border: 'none',
                  background: 'transparent',
                  cursor: 'pointer',
                  color: 'hsl(var(--danger))',
                }}
              >
                <Trash2 size={14} />
              </button>
            )}
          </div>
        ))}
        {podeEscrever && permiteFixar && (
          <div
            style={{
              display: 'grid',
              gridTemplateColumns: '1fr 1fr 1fr 2fr auto',
              gap: 8,
              marginTop: 12,
              alignItems: 'end',
            }}
          >
            <input
              className="tauze-input"
              type="date"
              value={nova.data}
              onChange={(e) => setNova({ ...nova, data: e.target.value })}
            />
            <input
              className="tauze-input"
              type="number"
              min="0"
              step="0.001"
              placeholder={`Qtd (${unidade})`}
              value={nova.quantidade}
              onChange={(e) => setNova({ ...nova, quantidade: e.target.value })}
            />
            <input
              className="tauze-input"
              type="number"
              min="0"
              step="0.01"
              placeholder="Preço (R$)"
              value={nova.preco}
              onChange={(e) => setNova({ ...nova, preco: e.target.value })}
            />
            <input
              className="tauze-input"
              type="text"
              placeholder="Observação (opcional)"
              value={nova.obs}
              onChange={(e) => setNova({ ...nova, obs: e.target.value })}
            />
            <button type="button" className="glass-btn secondary" onClick={adicionarFixacao}>
              <Plus size={14} /> Fixar
            </button>
          </div>
        )}
      </section>
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Cronograma de recebimento</h4>
        </div>
        <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
          Previsão do que o contrato vai render e quando. Não gera título a receber: o título nasce
          na nota de saída.
        </p>
        {valorContrato > 0 && (
          <div
            style={{ display: 'flex', gap: 24, flexWrap: 'wrap', fontWeight: 700, fontSize: 13 }}
          >
            <span>Contrato: R$ {num(valorContrato)}</span>
            <span>Programado: R$ {num(programado)}</span>
            <span>Sem data: R$ {num(Math.max(0, valorContrato - programado))}</span>
          </div>
        )}
        {cron.map((p) => (
          <div
            key={p.id}
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              fontSize: 12,
              padding: '4px 0',
            }}
          >
            <span style={{ textDecoration: p.status === 'FATURADA' ? 'line-through' : 'none' }}>
              {formatDateBR(p.data_prevista)} • R$ {num(p.valor)}
              {p.observacao ? ` • ${p.observacao}` : ''} •{' '}
              {p.status === 'FATURADA' ? 'faturada' : 'prevista'}
            </span>
            <span style={{ display: 'flex', gap: 8 }}>
              {podeEscrever && (
                <button
                  type="button"
                  className="glass-btn secondary"
                  onClick={() => alternarParcela(p)}
                >
                  {p.status === 'FATURADA' ? 'Reabrir' : 'Marcar faturada'}
                </button>
              )}
              {podeExcluir && (
                <button
                  type="button"
                  title="Remover parcela"
                  onClick={() => removerParcela(p.id)}
                  style={{
                    border: 'none',
                    background: 'transparent',
                    cursor: 'pointer',
                    color: 'hsl(var(--danger))',
                  }}
                >
                  <Trash2 size={14} />
                </button>
              )}
            </span>
          </div>
        ))}
        {podeEscrever && aprovado && (
          <>
            <div
              style={{
                display: 'grid',
                gridTemplateColumns: '1fr 1fr 2fr auto',
                gap: 8,
                marginTop: 12,
                alignItems: 'end',
              }}
            >
              <input
                className="tauze-input"
                type="date"
                value={novaParc.data}
                onChange={(e) => setNovaParc({ ...novaParc, data: e.target.value })}
              />
              <input
                className="tauze-input"
                type="number"
                min="0"
                step="0.01"
                placeholder="Valor (R$)"
                value={novaParc.valor}
                onChange={(e) => setNovaParc({ ...novaParc, valor: e.target.value })}
              />
              <input
                className="tauze-input"
                type="text"
                placeholder="Observação (opcional)"
                value={novaParc.obs}
                onChange={(e) => setNovaParc({ ...novaParc, obs: e.target.value })}
              />
              <button type="button" className="glass-btn secondary" onClick={adicionarParcela}>
                <Plus size={14} /> Programar
              </button>
            </div>
            {valorContrato > 0 && (
              <div
                style={{
                  display: 'flex',
                  gap: 8,
                  marginTop: 8,
                  alignItems: 'center',
                  fontSize: 12,
                }}
              >
                <input
                  className="tauze-input"
                  style={{ maxWidth: 110 }}
                  type="number"
                  min="1"
                  max="60"
                  placeholder="Nº parcelas"
                  value={nParcelas}
                  onChange={(e) => setNParcelas(e.target.value)}
                />
                <button type="button" className="glass-btn secondary" onClick={gerarParcelas}>
                  Dividir o saldo sem data, mensal, a partir da data acima
                </button>
              </div>
            )}
          </>
        )}
      </section>{' '}
    </SidePanel>
  );
};
