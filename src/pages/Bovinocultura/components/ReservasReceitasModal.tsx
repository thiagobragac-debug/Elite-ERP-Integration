import { lerTudo } from '../../../utils/supabasePaging';
import React, { useCallback, useEffect, useState } from 'react';
import { ClipboardList } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { usePermissions } from '../../../hooks/usePermissions';
import { formatDateBR, hojeBrasilia } from '../../../utils/date';
import { CampoNumero } from '../../../components/Form/CampoNumero';

interface Opcao {
  id: string;
  nome: string;
  unidade?: string | null;
}
interface Reserva {
  id: string;
  quantidade: number;
  quantidade_consumida: number;
  origem: string;
  descricao: string | null;
  data_prevista: string | null;
  lote: string | null;
  status: 'ATIVA' | 'CONSUMIDA' | 'LIBERADA';
  produto: { nome: string; unidade: string | null } | null;
}
interface Receita {
  id: string;
  numero: string;
  veterinario: string;
  crmv: string | null;
  validade: string;
  quantidade_autorizada: number | null;
  quantidade_utilizada: number;
  status: 'ATIVA' | 'CANCELADA';
  produto: { nome: string; unidade: string | null } | null;
}

const hojeISO = () => hojeBrasilia();
const fmt = (n: number) => Number(n).toLocaleString('pt-BR', { maximumFractionDigits: 3 });
const ORIGENS: Record<string, string> = {
  PROTOCOLO: 'Protocolo',
  CAMPANHA: 'Campanha',
  MANEJO: 'Manejo planejado',
  OUTRO: 'Outro',
};
const caixa = {
  padding: 12,
  border: '1px solid hsl(var(--border))',
  borderRadius: 12,
  display: 'grid',
  gap: 8,
} as const;

/** EST-29: reserva de estoque para manejo planejado e cadastro de receitas veterinárias. */
export const ReservasReceitasModal: React.FC<{ isOpen: boolean; onClose: () => void }> = ({
  isOpen,
  onClose,
}) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  const { can } = usePermissions();
  const canWrite = can('bovinocultura_sanidade', 'write');
  const [produtos, setProdutos] = useState<Opcao[]>([]);
  const [depositos, setDepositos] = useState<Opcao[]>([]);
  const [reservas, setReservas] = useState<Reserva[]>([]);
  const [receitas, setReceitas] = useState<Receita[]>([]);

  const [rProd, setRProd] = useState('');
  const [rDep, setRDep] = useState('');
  const [rLote, setRLote] = useState('');
  const [rQtd, setRQtd] = useState('');
  const [rOrigem, setROrigem] = useState('CAMPANHA');
  const [rDesc, setRDesc] = useState('');
  const [rData, setRData] = useState('');

  const [cProd, setCProd] = useState('');
  const [cNum, setCNum] = useState('');
  const [cVet, setCVet] = useState('');
  const [cCrmv, setCCrmv] = useState('');
  const [cEmi, setCEmi] = useState(hojeISO());
  const [cVal, setCVal] = useState('');
  const [cQtd, setCQtd] = useState('');

  const carregar = useCallback(async () => {
    if (!activeTenantId) {
      return;
    }
    const db = supabase as any;
    const [p, d, r, c] = await Promise.all([
      lerTudo<any>(
        db
          .from('produtos')
          .select('id, nome, unidade')
          .eq('tenant_id', activeTenantId)
          .eq('is_storable', true)
          .eq('is_active', true)
          .order('nome')
          .order('id')
      ),
      db
        .from('depositos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('fazenda_id', activeFarmId)
        .is('deleted_at', null)
        .order('nome'),
      db
        .from('reservas_estoque')
        .select(
          'id, quantidade, quantidade_consumida, origem, descricao, data_prevista, lote, status, produto:produtos(nome, unidade)'
        )
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false })
        .limit(100),
      db
        .from('receitas_veterinarias')
        .select(
          'id, numero, veterinario, crmv, validade, quantidade_autorizada, quantidade_utilizada, status, produto:produtos(nome, unidade)'
        )
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false })
        .limit(100),
    ]);
    setProdutos(p.data ?? []);
    setDepositos(d.data ?? []);
    setReservas(r.data ?? []);
    setReceitas(c.data ?? []);
  }, [activeTenantId, activeFarmId]);

  useEffect(() => {
    if (isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega ao abrir o painel
      void carregar();
    }
  }, [isOpen, carregar]);

  const reservar = async () => {
    const { error } = await (supabase as any).rpc('rpc_reservar_estoque', {
      p_tenant_id: activeTenantId,
      p_fazenda_id: activeFarmId,
      p_payload: {
        produto_id: rProd,
        deposito_id: rDep,
        lote: rLote || null,
        quantidade: rQtd,
        origem: rOrigem,
        descricao: rDesc || null,
        data_prevista: rData || null,
      },
    });
    if (error) {
      toast.error(error.message);
      return;
    }
    toast.success('Estoque reservado.');
    setRQtd('');
    setRDesc('');
    setRLote('');
    await carregar();
  };

  const liberar = async (id: string) => {
    const { error } = await (supabase as any).rpc('rpc_liberar_reserva', {
      p_id: id,
      p_tenant_id: activeTenantId,
    });
    if (error) {
      toast.error(error.message);
      return;
    }
    toast.success('Reserva liberada.');
    await carregar();
  };

  const cadastrarReceita = async () => {
    const { error } = await (supabase as any).rpc('rpc_registrar_receita', {
      p_tenant_id: activeTenantId,
      p_fazenda_id: activeFarmId,
      p_payload: {
        produto_id: cProd,
        numero: cNum,
        veterinario: cVet,
        crmv: cCrmv || null,
        data_emissao: cEmi,
        validade: cVal,
        quantidade_autorizada: cQtd || null,
      },
    });
    if (error) {
      toast.error(error.message);
      return;
    }
    toast.success('Receita cadastrada.');
    setCNum('');
    setCQtd('');
    await carregar();
  };

  const cancelarReceita = async (id: string) => {
    const { error } = await (supabase as any).rpc('rpc_cancelar_receita', {
      p_id: id,
      p_tenant_id: activeTenantId,
    });
    if (error) {
      toast.error(error.message);
      return;
    }
    toast.success('Receita cancelada.');
    await carregar();
  };

  const mudo = { fontSize: 13, color: 'hsl(var(--muted-foreground))' };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      title="Reservas e receitas"
      subtitle="Separe estoque para manejo planejado e registre as receitas veterinárias"
      icon={ClipboardList}
      hideSubmit
      size="820px"
    >
      <div style={{ gridColumn: 'span 4', display: 'flex', flexDirection: 'column', gap: 28 }}>
        <section>
          <h4 style={{ margin: '0 0 8px' }}>Reservas de estoque</h4>
          {canWrite && (
            <div style={caixa}>
              <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
                <select
                  className="tauze-input"
                  aria-label="Produto da reserva"
                  value={rProd}
                  onChange={(e) => setRProd(e.target.value)}
                >
                  <option value="">Produto</option>
                  {produtos.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.nome}
                    </option>
                  ))}
                </select>
                <select
                  className="tauze-input"
                  aria-label="Depósito da reserva"
                  value={rDep}
                  onChange={(e) => setRDep(e.target.value)}
                >
                  <option value="">
                    {activeFarmId ? 'Depósito' : 'Escolha uma fazenda para reservar'}
                  </option>
                  {depositos.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.nome}
                    </option>
                  ))}
                </select>
                <CampoNumero
                  casas={4}
                  milharComPonto
                  className="tauze-input"
                  aria-label="Quantidade a reservar"
                  min="0"
                  placeholder="Quantidade"
                  value={rQtd}
                  onChange={(e) => setRQtd(e.target.value)}
                />
                <input
                  className="tauze-input"
                  aria-label="Lote a reservar (opcional)"
                  placeholder="Lote (opcional)"
                  value={rLote}
                  onChange={(e) => setRLote(e.target.value)}
                />
              </div>
              <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
                <select
                  className="tauze-input"
                  aria-label="Origem da reserva"
                  value={rOrigem}
                  onChange={(e) => setROrigem(e.target.value)}
                >
                  {Object.entries(ORIGENS).map(([k, v]) => (
                    <option key={k} value={k}>
                      {v}
                    </option>
                  ))}
                </select>
                <input
                  className="tauze-input"
                  aria-label="Descrição da reserva"
                  placeholder="Ex: campanha de aftosa, protocolo IATF"
                  value={rDesc}
                  onChange={(e) => setRDesc(e.target.value)}
                />
                <input
                  className="tauze-input"
                  aria-label="Data prevista"
                  type="date"
                  value={rData}
                  onChange={(e) => setRData(e.target.value)}
                />
                <button
                  type="button"
                  className="primary-btn"
                  disabled={!rProd || !rDep || !rQtd}
                  onClick={reservar}
                >
                  Reservar
                </button>
              </div>
            </div>
          )}
          <div style={{ display: 'grid', gap: 6, marginTop: 10 }}>
            {reservas.length === 0 && <p style={mudo}>Nenhuma reserva de estoque.</p>}
            {reservas.map((r) => (
              <div
                key={r.id}
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  gap: 12,
                  fontSize: 13,
                  alignItems: 'center',
                  opacity: r.status === 'ATIVA' ? 1 : 0.6,
                }}
              >
                <span>
                  <strong>{r.produto?.nome ?? '—'}</strong> · {fmt(r.quantidade_consumida)} de{' '}
                  {fmt(r.quantidade)} {r.produto?.unidade ?? ''} usados · {ORIGENS[r.origem]}
                  {r.descricao ? ` · ${r.descricao}` : ''}
                  {r.lote ? ` · lote ${r.lote}` : ''}
                  {r.data_prevista ? ` · previsto ${formatDateBR(r.data_prevista)}` : ''}
                </span>
                <span style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
                  <span>
                    {r.status === 'ATIVA'
                      ? 'Ativa'
                      : r.status === 'CONSUMIDA'
                        ? 'Consumida'
                        : 'Liberada'}
                  </span>
                  {canWrite && r.status === 'ATIVA' && (
                    <button
                      type="button"
                      className="glass-btn secondary"
                      onClick={() => liberar(r.id)}
                    >
                      Liberar
                    </button>
                  )}
                </span>
              </div>
            ))}
          </div>
        </section>

        <section>
          <h4 style={{ margin: '0 0 8px' }}>Receitas veterinárias</h4>
          {canWrite && (
            <div style={caixa}>
              <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
                <select
                  className="tauze-input"
                  aria-label="Produto da receita"
                  value={cProd}
                  onChange={(e) => setCProd(e.target.value)}
                >
                  <option value="">Produto</option>
                  {produtos.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.nome}
                    </option>
                  ))}
                </select>
                <input
                  className="tauze-input"
                  aria-label="Número da receita"
                  placeholder="Nº da receita"
                  value={cNum}
                  onChange={(e) => setCNum(e.target.value)}
                />
                <input
                  className="tauze-input"
                  aria-label="Veterinário"
                  placeholder="Veterinário"
                  value={cVet}
                  onChange={(e) => setCVet(e.target.value)}
                />
                <input
                  className="tauze-input"
                  aria-label="CRMV"
                  placeholder="CRMV"
                  value={cCrmv}
                  onChange={(e) => setCCrmv(e.target.value)}
                />
              </div>
              <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
                <label style={mudo}>Emissão</label>
                <input
                  className="tauze-input"
                  aria-label="Emissão da receita"
                  type="date"
                  value={cEmi}
                  onChange={(e) => setCEmi(e.target.value)}
                />
                <label style={mudo}>Validade</label>
                <input
                  className="tauze-input"
                  aria-label="Validade da receita"
                  type="date"
                  value={cVal}
                  onChange={(e) => setCVal(e.target.value)}
                />
                <CampoNumero
                  casas={4}
                  milharComPonto
                  className="tauze-input"
                  aria-label="Quantidade autorizada"
                  min="0"
                  placeholder="Qtd. autorizada (opcional)"
                  value={cQtd}
                  onChange={(e) => setCQtd(e.target.value)}
                />
                <button
                  type="button"
                  className="primary-btn"
                  disabled={!cProd || !cNum || !cVet || !cVal}
                  onClick={cadastrarReceita}
                >
                  Cadastrar receita
                </button>
              </div>
            </div>
          )}
          <div style={{ display: 'grid', gap: 6, marginTop: 10 }}>
            {receitas.length === 0 && <p style={mudo}>Nenhuma receita cadastrada.</p>}
            {receitas.map((r) => (
              <div
                key={r.id}
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  gap: 12,
                  fontSize: 13,
                  alignItems: 'center',
                  opacity: r.status === 'ATIVA' ? 1 : 0.6,
                }}
              >
                <span>
                  <strong>{r.numero}</strong> · {r.produto?.nome ?? '—'} · {r.veterinario}
                  {r.crmv ? ` (${r.crmv})` : ''} · válida até {formatDateBR(r.validade)}
                  {r.quantidade_autorizada != null
                    ? ` · usou ${fmt(r.quantidade_utilizada)} de ${fmt(r.quantidade_autorizada)}`
                    : ` · usou ${fmt(r.quantidade_utilizada)}`}
                </span>
                <span style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
                  <span>{r.status === 'ATIVA' ? 'Ativa' : 'Cancelada'}</span>
                  {canWrite && r.status === 'ATIVA' && (
                    <button
                      type="button"
                      className="glass-btn secondary"
                      onClick={() => cancelarReceita(r.id)}
                    >
                      Cancelar
                    </button>
                  )}
                </span>
              </div>
            ))}
          </div>
        </section>
      </div>
    </SidePanel>
  );
};
