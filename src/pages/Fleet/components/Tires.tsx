import React, { useMemo, useState } from 'react';
import { CampoMoeda, CampoNumero } from '../../../components/Form/CampoNumero';
import toast from 'react-hot-toast';
import { Check, CircleDot, Edit3, History, Plus, Search, Trash2 } from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { formatDateBR } from '../../../utils/date';
import { TireEventPanel } from './TireEventPanel';
import {
  SITUACAO_PNEU,
  STATUS_PNEU,
  useMaquinasOpcoes,
  usePneus,
  type DadosPneu,
  type Pneu,
  type StatusPneu,
} from '../hooks/useFleetControls';

const unidade = (p: Pick<Pneu, 'tipo_medidor'>) =>
  /od[oô]metro|km/i.test(p.tipo_medidor || '') ? 'km' : 'h';

const num = (n: number) => Number(n).toLocaleString('pt-BR', { maximumFractionDigits: 1 });

/** Pneus por máquina, com posição, vida útil prevista e quanto já rodou. */
export const Tires: React.FC = () => {
  const { pneus, loading, savePneu, registerEvent, isSaving, deletePneu } = usePneus();
  const { motorizadas } = useMaquinasOpcoes();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('frota', 'write');
  const podeExcluir = can('frota', 'delete');

  const [busca, setBusca] = useState('');
  const [aberto, setAberto] = useState(false);
  const [emEdicao, setEmEdicao] = useState<Pneu | null>(null);
  const [chave, setChave] = useState(0);
  const [eventoDe, setEventoDe] = useState<Pneu | null>(null);

  const linhas = useMemo(() => {
    const t = busca.trim().toLowerCase();
    return pneus.filter(
      (p) =>
        !t ||
        p.maquina_nome.toLowerCase().includes(t) ||
        (p.numero_fogo || '').toLowerCase().includes(t) ||
        (p.marca || '').toLowerCase().includes(t) ||
        (p.posicao || '').toLowerCase().includes(t)
    );
  }, [pneus, busca]);
  const trocar = pneus.filter((p) => p.situacao === 'TROCAR').length;
  const atencao = pneus.filter((p) => p.situacao === 'ATENCAO').length;

  const abrir = (p: Pneu | null) => {
    setEmEdicao(p);
    setChave((n) => n + 1);
    setAberto(true);
  };

  const excluir = async (p: Pneu) => {
    const ok = await confirm({
      title: 'Excluir pneu',
      description: `O pneu ${p.numero_fogo || p.posicao || ''} de ${p.maquina_nome} sai do cadastro. Para só registrar que acabou, mude o status para Descartado.`,
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      deletePneu(p.id);
    }
  };

  return (
    <div className="fleet-tires">
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: '12px',
          marginBottom: '16px',
        }}
      >
        <div
          style={{ flex: 1, minWidth: '240px', fontSize: '13px', color: 'hsl(var(--text-muted))' }}
        >
          Pneus por máquina, com a vida útil prevista e quanto já rodou.
          {(trocar > 0 || atencao > 0) && (
            <strong style={{ color: trocar > 0 ? '#dc2626' : '#b45309', marginLeft: '6px' }}>
              {trocar > 0 ? `${trocar} para trocar` : ''}
              {trocar > 0 && atencao > 0 ? ' · ' : ''}
              {atencao > 0 ? `${atencao} perto do fim` : ''}
            </strong>
          )}
        </div>
        <div className="tauze-search-wrapper" style={{ minWidth: '200px' }}>
          <Search size={18} className="s-icon" />
          <input
            className="tauze-search-input"
            placeholder="Buscar pneu, máquina ou posição..."
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>
        {podeEscrever && (
          <button type="button" className="primary-btn" onClick={() => abrir(null)}>
            <Plus size={16} /> Novo pneu
          </button>
        )}
      </div>

      <ModernTable
        data={linhas}
        loading={loading}
        hideHeader={true}
        emptyState={
          <EmptyState
            title="Nenhum pneu cadastrado"
            description="Cadastre os pneus de cada máquina com a posição e a vida útil prevista para saber a hora de trocar."
            actionLabel={podeEscrever ? 'Novo pneu' : undefined}
            onAction={podeEscrever ? () => abrir(null) : undefined}
            icon={CircleDot}
          />
        }
        columns={[
          {
            header: 'Máquina / posição',
            accessor: (p: Pneu) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'left' }}>
                <span style={{ fontWeight: 800 }}>{p.maquina_nome}</span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {p.posicao || 'Sem posição'} · {STATUS_PNEU[p.status]}
                </span>
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'Pneu',
            accessor: (p: Pneu) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                <span style={{ fontWeight: 700 }}>{p.marca || '—'}</span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {[p.medida, p.numero_fogo && `fogo ${p.numero_fogo}`]
                    .filter(Boolean)
                    .join(' · ') || '—'}
                </span>
              </div>
            ),
            align: 'center' as const,
          },
          {
            header: 'Rodado',
            accessor: (p: Pneu) =>
              p.rodado === null ? (
                <span className="sub-meta">—</span>
              ) : (
                <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                  <span style={{ fontWeight: 700 }}>
                    {num(p.rodado)} {unidade(p)}
                    {p.vida_util_prevista ? ` de ${num(p.vida_util_prevista)}` : ''}
                  </span>
                  <span className="sub-meta" style={{ fontSize: '11px' }}>
                    {p.pct_vida !== null
                      ? `${num(p.pct_vida)}% da vida útil`
                      : 'sem meta de vida útil'}
                    {p.data_instalacao ? ` · desde ${formatDateBR(p.data_instalacao)}` : ''}
                  </span>
                </div>
              ),
            align: 'center' as const,
          },
          {
            header: 'Situação',
            accessor: (p: Pneu) => {
              if (!p.situacao) {
                return <span className="sub-meta">{STATUS_PNEU[p.status]}</span>;
              }
              const s = SITUACAO_PNEU[p.situacao];
              return (
                <span
                  style={{
                    fontSize: '11px',
                    fontWeight: 700,
                    color: s.cor,
                    background: s.fundo,
                    padding: '4px 10px',
                    borderRadius: '20px',
                    whiteSpace: 'nowrap',
                  }}
                >
                  {s.rotulo}
                </span>
              );
            },
            align: 'center' as const,
          },
        ]}
        actions={(p: Pneu) => (
          <div className="modern-actions">
            {podeEscrever && p.status !== 'DESCARTADO' && (
              <button className="action-dot" title="Eventos do pneu" onClick={() => setEventoDe(p)}>
                <History size={18} />
              </button>
            )}
            {podeEscrever && (
              <button className="action-dot edit" title="Editar" onClick={() => abrir(p)}>
                <Edit3 size={18} />
              </button>
            )}
            {podeExcluir && (
              <button className="action-dot delete" title="Excluir" onClick={() => excluir(p)}>
                <Trash2 size={18} />
              </button>
            )}
          </div>
        )}
      />

      <TireForm
        key={`pneu-${chave}`}
        isOpen={aberto}
        item={emEdicao}
        isSaving={isSaving}
        maquinas={motorizadas.map((m) => ({
          value: m.id,
          label: m.placa ? `${m.nome} (${m.placa})` : m.nome,
        }))}
        onClose={() => setAberto(false)}
        onSubmit={(d) => savePneu(d, { onSuccess: () => setAberto(false) })}
      />

      {eventoDe && (
        <TireEventPanel
          key={`evento-${eventoDe.id}`}
          isOpen
          pneu={eventoDe}
          isSaving={isSaving}
          maquinas={motorizadas.map((m) => ({
            value: m.id,
            label: m.placa ? `${m.nome} (${m.placa})` : m.nome,
          }))}
          onClose={() => setEventoDe(null)}
          onSubmit={(e) => registerEvent(e, { onSuccess: () => setEventoDe(null) })}
        />
      )}
    </div>
  );
};

const TireForm: React.FC<{
  isOpen: boolean;
  item: Pneu | null;
  isSaving: boolean;
  maquinas: { value: string; label: string }[];
  onClose: () => void;
  onSubmit: (d: DadosPneu) => void;
}> = ({ isOpen, item, isSaving, maquinas, onClose, onSubmit }) => {
  const [maquina, setMaquina] = useState(item?.maquina_id || '');
  const [status, setStatus] = useState<StatusPneu>(item?.status || 'EM_USO');
  const [posicao, setPosicao] = useState(item?.posicao || '');
  const [marca, setMarca] = useState(item?.marca || '');
  const [medida, setMedida] = useState(item?.medida || '');
  const [fogo, setFogo] = useState(item?.numero_fogo || '');
  const [instalacao, setInstalacao] = useState(item?.data_instalacao || '');
  const [medidor, setMedidor] = useState(
    item?.medidor_instalacao != null ? String(item.medidor_instalacao) : ''
  );
  const [vida, setVida] = useState(
    item?.vida_util_prevista != null ? String(item.vida_util_prevista) : ''
  );
  const [custo, setCusto] = useState(item?.custo != null ? String(item.custo) : '');
  const [observacao, setObservacao] = useState(item?.observacao || '');

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!maquina) {
      toast.error('Escolha a máquina do pneu.');
      return;
    }
    if (status === 'EM_USO' && !posicao.trim()) {
      toast.error('Pneu em uso precisa da posição (ex.: Dianteiro esquerdo).');
      return;
    }
    if (vida !== '' && Number(vida) <= 0) {
      toast.error('A vida útil prevista precisa ser maior que zero.');
      return;
    }
    if ((medidor !== '' && Number(medidor) < 0) || (custo !== '' && Number(custo) < 0)) {
      toast.error('Medidor e custo não podem ser negativos.');
      return;
    }
    onSubmit({
      id: item?.id,
      maquina_id: maquina,
      posicao: posicao.trim() || null,
      marca: marca.trim() || null,
      medida: medida.trim() || null,
      numero_fogo: fogo.trim() || null,
      status,
      data_instalacao: instalacao || null,
      medidor_instalacao: medidor === '' ? null : Number(medidor),
      vida_util_prevista: vida === '' ? null : Number(vida),
      custo: custo === '' ? null : Number(custo),
      observacao: observacao.trim() || null,
    });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title={item ? 'Editar pneu' : 'Novo pneu'}
      subtitle="Posição, vida útil prevista e leitura do medidor na instalação."
      icon={CircleDot}
      loading={isSaving}
      submitLabel={item ? 'Salvar alterações' : 'Cadastrar'}
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Máquina</label>
            <SearchableSelect
              value={maquina}
              onChange={(v: any) => setMaquina(v)}
              options={maquinas}
              placeholder="Selecione a máquina..."
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Status</label>
            <SearchableSelect
              value={status}
              onChange={(v: any) => setStatus(v)}
              options={Object.entries(STATUS_PNEU).map(([value, label]) => ({ value, label }))}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Posição</label>
            <input
              className="tauze-input"
              value={posicao}
              onChange={(e) => setPosicao(e.target.value)}
              placeholder="Ex.: Dianteiro esquerdo"
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Marca</label>
            <input
              className="tauze-input"
              value={marca}
              onChange={(e) => setMarca(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Medida</label>
            <input
              className="tauze-input"
              value={medida}
              onChange={(e) => setMedida(e.target.value)}
              placeholder="Ex.: 18.4-34"
            />
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Número de fogo</label>
            <input className="tauze-input" value={fogo} onChange={(e) => setFogo(e.target.value)} />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Data da instalação</label>
            <input
              className="tauze-input"
              type="date"
              value={instalacao}
              onChange={(e) => setInstalacao(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Medidor na instalação (h ou km)</label>
            <CampoNumero
              className="tauze-input"
              casas={1}
              min="0"
              value={medidor}
              onChange={(e) => setMedidor(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Vida útil prevista (h ou km)</label>
            <CampoNumero
              className="tauze-input"
              casas={0}
              min="0"
              value={vida}
              onChange={(e) => setVida(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Custo, R$</label>
            <CampoMoeda
              className="tauze-input"
              min="0"
              value={custo}
              onChange={(e) => setCusto(e.target.value)}
            />
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Observações</label>
            <textarea
              className="tauze-input tauze-textarea"
              rows={2}
              value={observacao}
              onChange={(e) => setObservacao(e.target.value)}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
