import React, { useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { BarChart3, Check, Edit3, Plus, Trash2, Truck } from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { formatDateBR, getTodayStr } from '../../../utils/date';
import { usaKm } from '../../../utils/manutencaoFrota';
import { usePermissions } from '../../../hooks/usePermissions';
import { useOperators } from '../hooks/useOperators';
import { FreightReport } from './FreightReport';
import {
  TIPOS_FRETE,
  useFreights,
  type DadosFrete,
  type Frete,
  type TipoFrete,
} from '../hooks/useFreights';

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const num = (n: number) => n.toLocaleString('pt-BR', { maximumFractionDigits: 1 });
const mesBR = (iso: string) => {
  const [a, m] = iso.slice(0, 7).split('-');
  return `${m}/${a}`;
};
const somaDias = (iso: string, dias: number) => {
  const d = new Date(`${iso}T12:00:00`);
  d.setDate(d.getDate() + dias);
  return d.toISOString().slice(0, 10);
};

const COR_TIPO: Record<TipoFrete, string> = {
  COMPRA: '#3b82f6',
  VENDA: '#f59e0b',
  INTERNO: '#10b981',
  PRESTACAO: '#8b5cf6',
};

/**
 * Fretes: A) compra e venda de animais, B) caminhão próprio movimentando a operação e
 * C) serviço prestado a terceiros. O caminhão próprio gera apontamento de uso (custo da máquina
 * congelado no dia); a transportadora de fora gera conta a pagar; o serviço a terceiros gera conta
 * a receber. O custo de compra e interno vai para os animais do lote; o de venda é despesa de venda.
 */
export const Freights: React.FC = () => {
  const { fretes, cpv, opcoes, loading, salvar, salvando, excluir, vencimentos } = useFreights();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('frota', 'write');
  const podeExcluir = can('frota', 'delete');

  const [aberto, setAberto] = useState(false);
  const [emEdicao, setEmEdicao] = useState<{
    f: Frete;
    venc: Awaited<ReturnType<typeof vencimentos>>;
  } | null>(null);
  const [chave, setChave] = useState(0);
  const [relatorio, setRelatorio] = useState(false);

  const mesAtual = getTodayStr().slice(0, 7);
  const resumo = useMemo(() => {
    const doMes = fretes.filter((f) => String(f.data).slice(0, 7) === mesAtual);
    const custo = doMes.reduce((a, f) => a + Number(f.custo_total || 0), 0);
    const prest = doMes.filter((f) => f.tipo === 'PRESTACAO');
    return {
      qtd: doMes.length,
      custo,
      receita: prest.reduce((a, f) => a + Number(f.valor_cobrado || 0), 0),
      margem: prest.reduce((a, f) => a + Number(f.margem || 0), 0),
    };
  }, [fretes, mesAtual]);

  const novo = () => {
    setEmEdicao(null);
    setChave((n) => n + 1);
    setAberto(true);
  };

  const editar = async (f: Frete) => {
    const venc = await vencimentos(f);
    setEmEdicao({ f, venc });
    setChave((n) => n + 1);
    setAberto(true);
  };

  const apagar = async (f: Frete) => {
    const ok = await confirm({
      title: 'Excluir frete',
      description: `${TIPOS_FRETE[f.tipo].rotulo} · ${f.origem} → ${f.destino} · ${formatDateBR(f.data)}. O apontamento do caminhão e os títulos em aberto deste frete também são excluídos.`,
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      excluir(f.id);
    }
  };

  if (relatorio) {
    return <FreightReport fretes={fretes} onVoltar={() => setRelatorio(false)} />;
  }

  return (
    <div className="freights">
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: '16px',
          marginBottom: '16px',
        }}
      >
        <div
          style={{ flex: 1, minWidth: '240px', fontSize: '13px', color: 'hsl(var(--text-muted))' }}
        >
          Fretes de animais (compra e venda), do caminhão próprio e de serviço a terceiros.
          <strong style={{ color: 'hsl(var(--text-main))' }}>
            {' '}
            Este mês: {resumo.qtd} frete(s) · custo {brl(resumo.custo)}
            {resumo.receita > 0
              ? ` · cobrado ${brl(resumo.receita)} · margem ${brl(resumo.margem)}`
              : ''}
          </strong>
        </div>
        <button type="button" className="secondary-btn" onClick={() => setRelatorio(true)}>
          <BarChart3 size={16} /> Relatório
        </button>
        {podeEscrever && (
          <button type="button" className="primary-btn" onClick={novo}>
            <Plus size={16} /> Novo frete
          </button>
        )}
      </div>

      {cpv.length > 0 && (
        <div
          style={{
            marginBottom: '20px',
            border: '1px solid hsl(var(--border))',
            borderRadius: '12px',
            overflow: 'hidden',
          }}
        >
          <div
            style={{
              padding: '10px 14px',
              fontWeight: 800,
              fontSize: '13px',
              background: 'hsl(var(--bg-main))',
            }}
          >
            Custo dos animais vendidos (maquinário e frete, congelado no mês da baixa)
          </div>
          <div style={{ overflowX: 'auto' }}>
            <table style={{ width: '100%', fontSize: '12px', borderCollapse: 'collapse' }}>
              <thead>
                <tr style={{ textAlign: 'left', color: 'hsl(var(--text-muted))' }}>
                  <th style={{ padding: '8px 14px' }}>Mês</th>
                  <th style={{ textAlign: 'right' }}>Animais</th>
                  <th style={{ textAlign: 'right' }}>Maquinário</th>
                  <th style={{ textAlign: 'right' }}>Frete dos animais</th>
                  <th style={{ textAlign: 'right' }}>Despesa de venda</th>
                  <th style={{ textAlign: 'right', padding: '8px 14px' }}>Total</th>
                </tr>
              </thead>
              <tbody>
                {cpv.map((c) => (
                  <tr key={c.mes} style={{ borderTop: '1px solid hsl(var(--border))' }}>
                    <td style={{ padding: '8px 14px' }}>{mesBR(String(c.mes))}</td>
                    <td style={{ textAlign: 'right' }}>{c.animais_baixados}</td>
                    <td style={{ textAlign: 'right' }}>{brl(Number(c.maquinario_vendidos))}</td>
                    <td style={{ textAlign: 'right' }}>
                      {brl(Number(c.frete_compra_interno_vendidos))}
                    </td>
                    <td style={{ textAlign: 'right' }}>{brl(Number(c.despesa_frete_venda))}</td>
                    <td style={{ textAlign: 'right', padding: '8px 14px', fontWeight: 700 }}>
                      {brl(Number(c.cpv_total))}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      <ModernTable
        data={fretes}
        loading={loading}
        hideHeader={true}
        emptyState={
          <EmptyState
            title="Nenhum frete lançado"
            description="Lance o frete de compra ou venda de animais, o uso do caminhão próprio ou o serviço prestado a terceiros."
            actionLabel={podeEscrever ? 'Novo frete' : undefined}
            onAction={podeEscrever ? novo : undefined}
            icon={Truck}
          />
        }
        columns={[
          {
            header: 'Data',
            accessor: (f: Frete) => (
              <span style={{ fontSize: '12px' }}>{formatDateBR(f.data)}</span>
            ),
            align: 'center' as const,
          },
          {
            header: 'Tipo',
            accessor: (f: Frete) => (
              <span
                style={{
                  fontSize: '11px',
                  fontWeight: 800,
                  padding: '3px 10px',
                  borderRadius: '999px',
                  color: COR_TIPO[f.tipo],
                  background: `${COR_TIPO[f.tipo]}1f`,
                  whiteSpace: 'nowrap',
                }}
              >
                {TIPOS_FRETE[f.tipo].letra} · {TIPOS_FRETE[f.tipo].rotulo}
              </span>
            ),
            align: 'left' as const,
          },
          {
            header: 'Rota',
            accessor: (f: Frete) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'left' }}>
                <span style={{ fontWeight: 700 }}>
                  {f.origem} → {f.destino}
                </span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {f.lote_nome ? `Lote ${f.lote_nome}` : 'Sem lote'}
                  {f.cabecas ? ` · ${f.cabecas} cab.` : ''}
                  {f.maquina_nome ? ` · ${f.maquina_nome}` : ''}
                  {f.transportadora_nome ? ` · ${f.transportadora_nome}` : ''}
                  {f.cliente_nome ? ` · ${f.cliente_nome}` : ''}
                </span>
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'Custo',
            accessor: (f: Frete) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                <span style={{ fontWeight: 700 }}>{brl(Number(f.custo_total))}</span>
                <span className="sub-meta" style={{ fontSize: '10px' }}>
                  {Number(f.custo_proprio) > 0 ? `próprio ${brl(Number(f.custo_proprio))}` : ''}
                  {Number(f.custo_proprio) > 0 && Number(f.valor_terceiro) > 0 ? ' · ' : ''}
                  {Number(f.valor_terceiro) > 0 ? `terceiro ${brl(Number(f.valor_terceiro))}` : ''}
                  {f.custo_por_cabeca ? ` · ${brl(Number(f.custo_por_cabeca))}/cab.` : ''}
                </span>
              </div>
            ),
            align: 'center' as const,
          },
          {
            header: 'Receita / margem',
            accessor: (f: Frete) =>
              f.tipo === 'PRESTACAO' ? (
                <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                  <span style={{ fontWeight: 700 }}>{brl(Number(f.valor_cobrado))}</span>
                  <span
                    className="sub-meta"
                    style={{
                      fontSize: '10px',
                      color: Number(f.margem) < 0 ? '#ef4444' : '#10b981',
                    }}
                  >
                    margem {brl(Number(f.margem))}
                  </span>
                  {f.maquina_id && Number(f.custo_proprio) === 0 && (
                    <span
                      className="sub-meta"
                      style={{ fontSize: '10px', color: '#f59e0b' }}
                      title="Informe o custo por km da máquina para a margem descontar o custo do caminhão."
                    >
                      sem custo do caminhão
                    </span>
                  )}
                </div>
              ) : (
                <span className="sub-meta">—</span>
              ),
            align: 'center' as const,
          },
        ]}
        actions={(f: Frete) => (
          <div className="modern-actions">
            {podeEscrever && (
              <button className="action-dot edit" title="Editar" onClick={() => editar(f)}>
                <Edit3 size={18} />
              </button>
            )}
            {podeExcluir && (
              <button className="action-dot delete" title="Excluir" onClick={() => apagar(f)}>
                <Trash2 size={18} />
              </button>
            )}
          </div>
        )}
      />

      <FreightForm
        key={`fr-${chave}`}
        isOpen={aberto}
        item={emEdicao?.f || null}
        venc={emEdicao?.venc || null}
        opcoes={opcoes}
        isSaving={salvando}
        onClose={() => setAberto(false)}
        onSubmit={(d) => {
          salvar(d, { onSuccess: () => setAberto(false) });
        }}
      />
    </div>
  );
};

interface FormProps {
  isOpen: boolean;
  item: Frete | null;
  venc: { pagar: string; metodo: string; receber: string } | null;
  opcoes: {
    maquinas: any[];
    lotes: any[];
    transportadoras: { id: string; nome: string }[];
    clientes: { id: string; nome: string }[];
  };
  isSaving: boolean;
  onClose: () => void;
  onSubmit: (d: DadosFrete) => void;
}

const METODOS = ['Boleto', 'PIX', 'Transferência', 'Dinheiro'];

const FreightForm: React.FC<FormProps> = ({
  isOpen,
  item,
  venc,
  opcoes,
  isSaving,
  onClose,
  onSubmit,
}) => {
  const { ativos: operadoresAtivos } = useOperators();
  const [tipo, setTipo] = useState<TipoFrete>(item?.tipo || 'COMPRA');
  const [data, setData] = useState(item?.data || getTodayStr());
  const [origem, setOrigem] = useState(item?.origem || '');
  const [destino, setDestino] = useState(item?.destino || '');
  const [loteId, setLoteId] = useState(item?.lote_id || '');
  const [cabecas, setCabecas] = useState(item?.cabecas ? String(item.cabecas) : '');
  const [peso, setPeso] = useState(item?.peso_kg ? String(item.peso_kg) : '');
  const [maquinaId, setMaquinaId] = useState(item?.maquina_id || '');
  const [uso, setUso] = useState(item?.uso ? String(item.uso) : '');
  const [operador, setOperador] = useState(item?.operador || '');
  const [transpId, setTranspId] = useState(item?.transportadora_id || '');
  const [valorTerc, setValorTerc] = useState(
    item && Number(item.valor_terceiro) > 0 ? String(item.valor_terceiro) : ''
  );
  const [vencPagar, setVencPagar] = useState(venc?.pagar || '');
  const [metodo, setMetodo] = useState(venc?.metodo || 'Boleto');
  const [clienteId, setClienteId] = useState(item?.cliente_id || '');
  const [valorCobr, setValorCobr] = useState(
    item && Number(item.valor_cobrado) > 0 ? String(item.valor_cobrado) : ''
  );
  const [vencReceber, setVencReceber] = useState(venc?.receber || '');
  const [observacao, setObservacao] = useState(item?.observacao || '');

  const maquina = opcoes.maquinas.find((m) => m.id === maquinaId);
  const emKm = usaKm(maquina?.tipo_medidor);
  const prestacao = tipo === 'PRESTACAO';

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const terc = valorTerc === '' ? 0 : Number(valorTerc);
    const u = uso === '' ? null : Number(uso);
    const cobr = valorCobr === '' ? 0 : Number(valorCobr);
    if (!origem.trim() || !destino.trim()) {
      toast.error('Informe a origem e o destino do frete.');
      return;
    }
    if (!data || data > getTodayStr()) {
      toast.error('Informe uma data que não esteja no futuro.');
      return;
    }
    if (maquinaId && !(u && u > 0)) {
      toast.error(`Informe o uso do caminhão em ${emKm ? 'km' : 'horas'}.`);
      return;
    }
    if (!maquinaId && !(terc > 0)) {
      toast.error('Informe o custo: caminhão próprio (máquina e uso) ou valor da transportadora.');
      return;
    }
    if (terc > 0 && vencPagar && !transpId) {
      toast.error('Selecione a transportadora para gerar a conta a pagar.');
      return;
    }
    if (prestacao) {
      if (!maquinaId) {
        toast.error('Serviço a terceiros usa o caminhão da fazenda: selecione a máquina.');
        return;
      }
      if (!clienteId || !(cobr > 0)) {
        toast.error('Informe o cliente e o valor cobrado.');
        return;
      }
    }
    onSubmit({
      id: item?.id,
      tipo,
      data,
      origem: origem.trim(),
      destino: destino.trim(),
      lote_id: prestacao ? null : loteId || null,
      cabecas: cabecas ? Number(cabecas) : null,
      peso_kg: peso ? Number(peso) : null,
      maquina_id: maquinaId || null,
      uso: maquinaId ? u : null,
      operador: operador || null,
      transportadora_id: transpId || null,
      valor_terceiro: terc,
      vencimento_pagar: terc > 0 && vencPagar ? vencPagar : null,
      metodo_pagamento: terc > 0 && vencPagar ? metodo : null,
      cliente_id: prestacao ? clienteId : null,
      valor_cobrado: prestacao ? cobr : 0,
      vencimento_receber: prestacao && vencReceber ? vencReceber : null,
      observacao: observacao || null,
    });
  };

  const sec = { marginBottom: 0 } as const;

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title={item ? 'Editar frete' : 'Novo frete'}
      subtitle={TIPOS_FRETE[tipo].ajuda}
      icon={Truck}
      loading={isSaving}
      submitLabel={item ? 'Salvar alterações' : 'Lançar frete'}
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={sec}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Tipo de frete</label>
            <div
              style={{
                display: 'grid',
                gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))',
                gap: '8px',
              }}
            >
              {(Object.keys(TIPOS_FRETE) as TipoFrete[]).map((t) => (
                <button
                  key={t}
                  type="button"
                  disabled={!!item && item.tipo !== t}
                  onClick={() => setTipo(t)}
                  style={{
                    textAlign: 'left',
                    padding: '10px 12px',
                    borderRadius: '12px',
                    cursor: item && item.tipo !== t ? 'not-allowed' : 'pointer',
                    opacity: item && item.tipo !== t ? 0.45 : 1,
                    border: `2px solid ${tipo === t ? COR_TIPO[t] : 'hsl(var(--border))'}`,
                    background: tipo === t ? `${COR_TIPO[t]}14` : 'transparent',
                    color: 'hsl(var(--text-main))',
                  }}
                >
                  <div style={{ fontWeight: 800, fontSize: '12px', color: COR_TIPO[t] }}>
                    {TIPOS_FRETE[t].letra}
                  </div>
                  <div style={{ fontWeight: 700, fontSize: '13px' }}>{TIPOS_FRETE[t].rotulo}</div>
                </button>
              ))}
            </div>
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Data</label>
            <input
              className="tauze-input"
              type="date"
              max={getTodayStr()}
              value={data}
              onChange={(e) => setData(e.target.value)}
            />
          </div>
          {!prestacao ? (
            <div className="tauze-field-group">
              <label className="tauze-label">Lote (opcional)</label>
              <SearchableSelect
                value={loteId}
                onChange={(v: any) => setLoteId(v)}
                options={[
                  { value: '', label: 'Nenhum' },
                  ...opcoes.lotes.map((l) => ({ value: l.id, label: l.nome })),
                ]}
              />
            </div>
          ) : (
            <div className="tauze-field-group" />
          )}
          <div className="tauze-field-group">
            <label className="tauze-label">Origem</label>
            <input
              className="tauze-input"
              value={origem}
              onChange={(e) => setOrigem(e.target.value)}
              placeholder="Ex.: Fazenda Boa Vista"
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Destino</label>
            <input
              className="tauze-input"
              value={destino}
              onChange={(e) => setDestino(e.target.value)}
              placeholder="Ex.: Frigorífico"
            />
          </div>
          {!prestacao && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">Cabeças (opcional)</label>
                <input
                  className="tauze-input"
                  type="number"
                  min="1"
                  value={cabecas}
                  onChange={(e) => setCabecas(e.target.value)}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">Peso da carga, kg (opcional)</label>
                <input
                  className="tauze-input"
                  type="number"
                  min="0"
                  value={peso}
                  onChange={(e) => setPeso(e.target.value)}
                />
              </div>
            </>
          )}
        </div>
      </section>

      <section className="tauze-form-section" style={{ ...sec, marginTop: '16px' }}>
        <div style={{ fontWeight: 800, fontSize: '13px', marginBottom: '8px' }}>
          Caminhão próprio {prestacao ? '' : '(opcional)'}
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Caminhão</label>
            <SearchableSelect
              value={maquinaId}
              onChange={(v: any) => setMaquinaId(v)}
              options={[
                ...(prestacao ? [] : [{ value: '', label: 'Não usei caminhão próprio' }]),
                ...opcoes.maquinas.map((m) => ({ value: m.id, label: m.nome })),
              ]}
              placeholder="Selecione o caminhão..."
            />
          </div>
          {maquinaId && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">Uso ({emKm ? 'km' : 'h'})</label>
                <input
                  className="tauze-input"
                  type="number"
                  min="0"
                  step="0.5"
                  value={uso}
                  onChange={(e) => setUso(e.target.value)}
                  placeholder={emKm ? 'Ex.: 180' : 'Ex.: 6'}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">Motorista (opcional)</label>
                <SearchableSelect
                  value={operador}
                  onChange={(v: any) => setOperador(v)}
                  options={[
                    { value: '', label: 'Nenhum' },
                    ...operadoresAtivos.map((o) => ({ value: o.nome, label: o.nome })),
                  ]}
                  creatable={true}
                  placeholder="Selecione ou digite..."
                />
              </div>
              <div
                className="tauze-field-hint"
                style={{ gridColumn: '1 / -1', fontSize: '12px', color: 'hsl(var(--text-muted))' }}
              >
                O custo por {emKm ? 'km' : 'hora'} da máquina no dia fica gravado num apontamento de
                uso gerado por este frete.
              </div>
            </>
          )}
        </div>
      </section>

      <section className="tauze-form-section" style={{ ...sec, marginTop: '16px' }}>
        <div style={{ fontWeight: 800, fontSize: '13px', marginBottom: '8px' }}>
          Transportadora de fora (opcional)
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">Transportadora</label>
            <SearchableSelect
              value={transpId}
              onChange={(v: any) => setTranspId(v)}
              options={[
                { value: '', label: 'Nenhuma' },
                ...opcoes.transportadoras.map((t) => ({ value: t.id, label: t.nome })),
              ]}
              placeholder="Selecione..."
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Valor do frete (R$)</label>
            <input
              className="tauze-input"
              type="number"
              min="0"
              step="0.01"
              value={valorTerc}
              onChange={(e) => setValorTerc(e.target.value)}
            />
          </div>
          {Number(valorTerc) > 0 && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">Vencimento (gera conta a pagar)</label>
                <input
                  className="tauze-input"
                  type="date"
                  value={vencPagar}
                  onChange={(e) => setVencPagar(e.target.value)}
                />
                <button
                  type="button"
                  className="glass-btn secondary"
                  style={{ marginTop: '6px' }}
                  onClick={() => setVencPagar(somaDias(data, 30))}
                >
                  +30 dias
                </button>
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">Forma de pagamento</label>
                <SearchableSelect
                  value={metodo}
                  onChange={(v: any) => setMetodo(v)}
                  options={METODOS.map((m) => ({ value: m, label: m }))}
                />
              </div>
              <div
                className="tauze-field-hint"
                style={{ gridColumn: '1 / -1', fontSize: '12px', color: 'hsl(var(--text-muted))' }}
              >
                Sem vencimento, o valor entra só como custo; nada vai para o Contas a Pagar.
              </div>
            </>
          )}
        </div>
      </section>

      {prestacao && (
        <section className="tauze-form-section" style={{ ...sec, marginTop: '16px' }}>
          <div style={{ fontWeight: 800, fontSize: '13px', marginBottom: '8px' }}>
            Cobrança do serviço
          </div>
          <div className="tauze-input-grid grid-col-2">
            <div className="tauze-field-group">
              <label className="tauze-label">Cliente</label>
              <SearchableSelect
                value={clienteId}
                onChange={(v: any) => setClienteId(v)}
                options={opcoes.clientes.map((c) => ({ value: c.id, label: c.nome }))}
                placeholder="Selecione o cliente..."
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Valor cobrado (R$)</label>
              <input
                className="tauze-input"
                type="number"
                min="0"
                step="0.01"
                value={valorCobr}
                onChange={(e) => setValorCobr(e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Vencimento (gera conta a receber)</label>
              <input
                className="tauze-input"
                type="date"
                value={vencReceber}
                onChange={(e) => setVencReceber(e.target.value)}
              />
              <button
                type="button"
                className="glass-btn secondary"
                style={{ marginTop: '6px' }}
                onClick={() => setVencReceber(somaDias(data, 30))}
              >
                +30 dias
              </button>
            </div>
          </div>
        </section>
      )}

      <section className="tauze-form-section" style={{ ...sec, marginTop: '16px' }}>
        <div className="tauze-field-group">
          <label className="tauze-label">Observações</label>
          <textarea
            className="tauze-input tauze-textarea"
            rows={2}
            value={observacao}
            onChange={(e) => setObservacao(e.target.value)}
          />
        </div>
      </section>
    </SidePanel>
  );
};
