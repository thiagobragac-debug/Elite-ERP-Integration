import { concordar, quantos } from '../../../lib/concordar';
import React, { useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { useSearchParams } from 'react-router-dom';
import {
  AlertTriangle,
  Check,
  ClipboardCheck,
  Eye,
  ListChecks,
  Plus,
  Search,
  Trash2,
} from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { DateInput } from '../../../components/Form/DateInput';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { formatDateBR, hojeBrasilia } from '../../../utils/date';
import { usaKm } from '../../../utils/manutencaoFrota';
import { useOperators } from '../hooks/useOperators';
import { PendenciasAparelho } from './PendenciasAparelho';
import {
  STATUS_CHECKLIST,
  checklistPadrao,
  useChecklists,
  useMaquinasOpcoes,
  useModelosChecklist,
  type Checklist as ChecklistRegistro,
  type ItemChecklist,
  type DadosChecklist,
  type MaquinaOpcao,
} from '../hooks/useFleetControls';

/** Inspeção diária da máquina antes de operar; funciona sem sinal (fica guardada e é enviada depois). */
export const Checklist: React.FC = () => {
  const {
    checklists,
    loading,
    fila,
    corrigirGuardado,
    saveChecklist,
    isSaving,
    deleteChecklist,
    novoIdChecklist,
  } = useChecklists();
  const { maquinas } = useMaquinasOpcoes();
  const { ativos: operadores } = useOperators();
  const { modelos, modelosProntos, itensDoTipo, salvarModelo, salvandoModelo, restaurarModelo } =
    useModelosChecklist();
  const [editorAberto, setEditorAberto] = useState(false);
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('frota', 'write');
  const podeExcluir = can('frota', 'delete');

  const [busca, setBusca] = useState('');
  // aberto pela tela de campo: a máquina escolhida lá já vem no formulário
  const [params, setParams] = useSearchParams();
  const maquinaDoCampo = params.get('maquina') || '';
  const [aberto, setAberto] = useState(!!maquinaDoCampo && podeEscrever);
  const [chave, setChave] = useState(0);
  const [corrigindo, setCorrigindo] = useState<DadosChecklist | null>(null);
  const [ver, setVer] = useState<ChecklistRegistro | null>(null);

  const linhas = useMemo(() => {
    const t = busca.trim().toLowerCase();
    return checklists.filter(
      (c) =>
        !t ||
        c.maquina_nome.toLowerCase().includes(t) ||
        (c.operador || '').toLowerCase().includes(t)
    );
  }, [checklists, busca]);
  const hoje = hojeBrasilia();
  const bloqueiosHoje = checklists.filter((c) => c.data === hoje && c.status === 'BLOQUEIO').length;

  const abrir = () => {
    setCorrigindo(null);
    setChave((n) => n + 1);
    setAberto(true);
  };

  const fechar = () => {
    setAberto(false);
    setCorrigindo(null);
    if (maquinaDoCampo) {
      setParams(
        (p) => {
          const n = new URLSearchParams(p);
          n.delete('maquina');
          return n;
        },
        { replace: true }
      );
    }
  };

  const excluir = async (c: ChecklistRegistro) => {
    const ok = await confirm({
      title: 'Excluir checklist',
      description: `O checklist de ${c.maquina_nome} em ${formatDateBR(c.data)} sai do histórico.`,
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      deleteChecklist(c.id);
    }
  };

  return (
    <div className="fleet-checklist">
      {fila.total > 0 && (
        <PendenciasAparelho
          rotulo="checklist(s)"
          linhas={fila.itens.map((i) => ({
            id: i.id,
            titulo: `${maquinas.find((m: any) => m.id === i.registro.maquina_id)?.nome || 'Máquina'} · checklist`,
            detalhe: formatDateBR(String(i.registro.data)),
            guardadoEm: i.guardadoEm,
            recusado: i.situacao === 'RECUSADO',
            motivo: i.ultimoErro,
            tentativas: i.tentativas,
          }))}
          onReenviar={(id) => (id ? fila.reenviarUm(id) : fila.enviarTudo())}
          onDescartar={fila.descartar}
          onCorrigir={(id) => {
            const it = fila.itens.find((x) => x.id === id);
            if (it) {
              setCorrigindo(it.registro);
              setChave((n) => n + 1);
              setAberto(true);
            }
          }}
        />
      )}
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
          Inspeção diária antes de operar: óleo, água, freios, luzes e vazamentos.
          {bloqueiosHoje > 0 && (
            <strong style={{ color: '#dc2626', marginLeft: '6px' }}>
              {concordar(`${bloqueiosHoje} máquina(s) reprovada(s) hoje`)}
            </strong>
          )}
        </div>
        <div className="tauze-search-wrapper" style={{ minWidth: '200px' }}>
          <Search size={18} className="s-icon" />
          <input
            className="tauze-search-input"
            placeholder="Buscar máquina ou operador..."
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>
        {podeEscrever && (
          <button type="button" className="secondary-btn" onClick={() => setEditorAberto(true)}>
            <ListChecks size={16} /> Modelos
          </button>
        )}
        {podeEscrever && (
          <button type="button" className="primary-btn" onClick={abrir}>
            <Plus size={16} /> Novo checklist
          </button>
        )}
      </div>

      <ModernTable
        data={linhas}
        loading={loading}
        hideHeader={true}
        emptyState={
          <EmptyState
            title="Nenhum checklist registrado"
            description="O operador confere a máquina antes de sair e registra o que estiver com problema; item crítico reprovado avisa que ela não deve operar."
            actionLabel={podeEscrever ? 'Novo checklist' : undefined}
            onAction={podeEscrever ? abrir : undefined}
            icon={ClipboardCheck}
          />
        }
        columns={[
          {
            header: 'Máquina',
            accessor: (c: ChecklistRegistro) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'left' }}>
                <span style={{ fontWeight: 800 }}>{c.maquina_nome}</span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {formatDateBR(c.data)}
                  {c.operador ? ` · ${c.operador}` : ''}
                </span>
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'Resultado',
            accessor: (c: ChecklistRegistro) => {
              const s = STATUS_CHECKLIST[c.status];
              return (
                <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                  <span
                    style={{
                      alignSelf: 'center',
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
                  <span className="sub-meta" style={{ fontSize: '11px', marginTop: '2px' }}>
                    {c.qtd_reprovados > 0
                      ? concordar(`${c.qtd_reprovados} item(ns) reprovado(s)`)
                      : quantos(c.itens.length, 'item conferido', 'itens conferidos')}
                  </span>
                </div>
              );
            },
            align: 'center' as const,
          },
        ]}
        actions={(c: ChecklistRegistro) => (
          <div className="modern-actions">
            <button className="action-dot" title="Ver itens" onClick={() => setVer(c)}>
              <Eye size={18} />
            </button>
            {podeExcluir && (
              <button className="action-dot delete" title="Excluir" onClick={() => excluir(c)}>
                <Trash2 size={18} />
              </button>
            )}
          </div>
        )}
      />

      <ChecklistForm
        key={`chk-${chave}`}
        isOpen={aberto}
        isSaving={isSaving}
        maquinas={maquinas}
        operadores={operadores.map((o) => o.nome)}
        itensDoTipo={itensDoTipo}
        novoId={novoIdChecklist}
        inicial={corrigindo}
        maquinaInicial={modelosProntos ? maquinaDoCampo : ''}
        aguardando={!modelosProntos && !!maquinaDoCampo}
        onClose={fechar}
        onSubmit={(d) => {
          if (corrigindo) {
            corrigirGuardado(d)
              .then(fechar)
              .catch((err) => toast.error(`Não foi enviado: ${err?.message || 'sem conexão'}`));
            return;
          }
          saveChecklist(d, { onSuccess: fechar });
        }}
      />

      <ModeloEditor
        isOpen={editorAberto}
        isSaving={salvandoModelo}
        tipos={Array.from(new Set(maquinas.map((m) => m.tipo || '').filter(Boolean)))}
        modelos={modelos}
        padrao={checklistPadrao}
        onClose={() => setEditorAberto(false)}
        onSave={salvarModelo}
        onRestore={restaurarModelo}
      />

      <SidePanel
        isOpen={!!ver}
        onClose={() => setVer(null)}
        title={ver ? `Checklist · ${ver.maquina_nome}` : 'Checklist'}
        subtitle={ver ? `${formatDateBR(ver.data)}${ver.operador ? ` · ${ver.operador}` : ''}` : ''}
        icon={ClipboardCheck}
        isReadOnly
      >
        {ver && (
          <section className="tauze-form-section" style={{ marginBottom: 0 }}>
            {ver.itens.map((i, idx) => (
              <div
                key={`${i.item}-${idx}`}
                style={{
                  display: 'flex',
                  gap: '10px',
                  alignItems: 'flex-start',
                  padding: '8px 0',
                  borderBottom: '1px solid hsl(var(--border) / 0.5)',
                }}
              >
                <span style={{ color: i.ok ? '#059669' : '#dc2626', marginTop: '2px' }}>
                  {i.ok ? <Check size={16} /> : <AlertTriangle size={16} />}
                </span>
                <div style={{ flex: 1 }}>
                  <div style={{ fontWeight: 700 }}>
                    {i.item}
                    {i.critico ? (
                      <span className="sub-meta" style={{ marginLeft: '6px', fontSize: '10px' }}>
                        Crítico
                      </span>
                    ) : null}
                  </div>
                  {i.obs && <div className="sub-meta">{i.obs}</div>}
                </div>
              </div>
            ))}
            {ver.leitura_suspeita && (
              <p style={{ marginTop: '12px', fontSize: '13px', color: '#b45309' }}>
                A leitura informada ({Number(ver.leitura_medidor).toLocaleString('pt-BR')}) não
                combina com as outras desta máquina e não foi usada no medidor.
              </p>
            )}
            {ver.observacao && (
              <p style={{ marginTop: '12px', fontSize: '13px' }}>{ver.observacao}</p>
            )}
          </section>
        )}
      </SidePanel>
    </div>
  );
};

const ChecklistForm: React.FC<{
  isOpen: boolean;
  isSaving: boolean;
  maquinas: MaquinaOpcao[];
  operadores: string[];
  itensDoTipo: (tipo: string | null | undefined) => ItemChecklist[];
  novoId: () => string;
  /** checklist guardado no aparelho e recusado, aberto para corrigir (mantém o mesmo id) */
  inicial?: import('../hooks/useFleetControls').DadosChecklist | null;
  maquinaInicial?: string;
  /** os itens do cliente ainda estão carregando */
  aguardando?: boolean;
  onClose: () => void;
  onSubmit: (d: import('../hooks/useFleetControls').DadosChecklist) => void;
}> = ({
  isOpen,
  isSaving,
  maquinas,
  operadores,
  itensDoTipo,
  novoId,
  inicial,
  maquinaInicial = '',
  aguardando = false,
  onClose,
  onSubmit,
}) => {
  const hoje = hojeBrasilia();
  const [maquina, setMaquina] = useState(inicial?.maquina_id || '');
  const [data, setData] = useState(inicial?.data || hoje);
  const [operador, setOperador] = useState(inicial?.operador || '');
  const [leitura, setLeitura] = useState(
    inicial?.leitura_medidor != null ? String(inicial.leitura_medidor) : ''
  );
  const [itens, setItens] = useState<ItemChecklist[]>(inicial?.itens || []);
  // a lista de máquinas (e o modelo do tipo) pode chegar depois do formulário
  const doCampo = maquinas.find((m) => m.id === maquinaInicial);
  const [preparado, setPreparado] = useState(!!inicial || (!maquinaInicial && !aguardando));
  if (!preparado && doCampo) {
    setPreparado(true);
    setMaquina(doCampo.id);
    setItens(itensDoTipo(doCampo.tipo));
  }
  const [observacao, setObservacao] = useState(inicial?.observacao || '');
  // o id nasce com o formulário: reenviar o mesmo checklist nunca duplica
  const [id] = useState(() => inicial?.id || novoId());

  const escolher = (mid: string) => {
    setMaquina(mid);
    const m = maquinas.find((x) => x.id === mid);
    setItens(itensDoTipo(m?.tipo));
  };

  const marcar = (idx: number, patch: Partial<ItemChecklist>) =>
    setItens((l) => l.map((i, n) => (n === idx ? { ...i, ...patch } : i)));

  const reprovados = itens.filter((i) => !i.ok);
  const criticos = reprovados.filter((i) => i.critico);
  const maquinaEscolhida = maquinas.find((m) => m.id === maquina);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!maquina) {
      toast.error('Escolha a máquina.');
      return;
    }
    if (data > hoje) {
      toast.error('A data do checklist não pode ser futura.');
      return;
    }
    if (itens.length === 0) {
      toast.error('O checklist precisa de pelo menos um item.');
      return;
    }
    if (leitura !== '' && Number(leitura) < 0) {
      toast.error('A leitura do medidor não pode ser negativa.');
      return;
    }
    onSubmit({
      id,
      maquina_id: maquina,
      fazenda_id: maquinaEscolhida?.fazenda_id ?? inicial?.fazenda_id ?? null,
      data,
      operador: operador.trim() || null,
      leitura_medidor: leitura === '' ? null : Number(leitura),
      itens,
      observacao: observacao.trim() || null,
    });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title="Novo checklist"
      subtitle="Confira a máquina antes de operar e marque o que estiver com problema."
      icon={ClipboardCheck}
      loading={isSaving}
      submitLabel="Registrar checklist"
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Máquina</label>
            <SearchableSelect
              value={maquina}
              onChange={(v: any) => escolher(v)}
              options={maquinas.map((m) => ({
                value: m.id,
                label: m.placa ? `${m.nome} (${m.placa})` : m.nome,
              }))}
              placeholder="Selecione a máquina..."
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Data</label>
            <DateInput value={data} max={hoje} onChange={(e) => setData(e.target.value)} />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              {!maquina
                ? 'Leitura do medidor'
                : usaKm(maquinaEscolhida?.tipo_medidor)
                  ? 'Hodômetro (km)'
                  : 'Horímetro (h)'}
            </label>
            <CampoNumero
              casas={1}
              min="0"
              value={leitura}
              onChange={(e) => setLeitura(e.target.value)}
            />
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Operador</label>
            <SearchableSelect
              value={operador}
              onChange={(v: any) => setOperador(v)}
              options={[
                { value: '', label: 'Não informar' },
                ...operadores.map((n) => ({ value: n, label: n })),
              ]}
            />
          </div>
        </div>

        {itens.length > 0 && (
          <div style={{ marginTop: '16px' }}>
            {itens.map((i, idx) => (
              <div
                key={`${i.item}-${idx}`}
                style={{
                  padding: '10px 0',
                  borderBottom: '1px solid hsl(var(--border) / 0.5)',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    flexWrap: 'wrap',
                  }}
                >
                  <span style={{ flex: 1, minWidth: '160px', fontWeight: 700, fontSize: '14px' }}>
                    {i.item}
                    {i.critico && (
                      <span className="sub-meta" style={{ marginLeft: '6px', fontSize: '10px' }}>
                        Crítico
                      </span>
                    )}
                  </span>
                  <button
                    type="button"
                    onClick={() => marcar(idx, { ok: true, obs: undefined })}
                    style={{
                      minWidth: '84px',
                      padding: '8px 12px',
                      borderRadius: '10px',
                      border: '1px solid',
                      fontWeight: 700,
                      cursor: 'pointer',
                      borderColor: i.ok ? '#059669' : 'hsl(var(--border))',
                      background: i.ok ? 'rgba(16, 185, 129, 0.14)' : 'transparent',
                      color: i.ok ? '#059669' : 'inherit',
                    }}
                  >
                    OK
                  </button>
                  <button
                    type="button"
                    onClick={() => marcar(idx, { ok: false })}
                    style={{
                      minWidth: '84px',
                      padding: '8px 12px',
                      borderRadius: '10px',
                      border: '1px solid',
                      fontWeight: 700,
                      cursor: 'pointer',
                      borderColor: !i.ok ? '#dc2626' : 'hsl(var(--border))',
                      background: !i.ok ? 'rgba(239, 68, 68, 0.12)' : 'transparent',
                      color: !i.ok ? '#dc2626' : 'inherit',
                    }}
                  >
                    Problema
                  </button>
                </div>
                {!i.ok && (
                  <input
                    className="tauze-input"
                    style={{ marginTop: '8px' }}
                    placeholder="O que foi visto? (opcional)"
                    value={i.obs || ''}
                    onChange={(e) => marcar(idx, { obs: e.target.value })}
                  />
                )}
              </div>
            ))}
          </div>
        )}

        {reprovados.length > 0 && (
          <div
            style={{
              marginTop: '14px',
              padding: '10px 14px',
              borderRadius: '12px',
              fontSize: '13px',
              fontWeight: 700,
              color: criticos.length > 0 ? '#dc2626' : '#b45309',
              background:
                criticos.length > 0 ? 'rgba(239, 68, 68, 0.12)' : 'rgba(245, 158, 11, 0.14)',
            }}
          >
            {criticos.length > 0
              ? `Item crítico reprovado (${criticos.map((c) => c.item).join(', ')}): a máquina não deve operar até a manutenção avaliar.`
              : concordar(
                  `${reprovados.length} item(ns) com problema: registre e avise a manutenção.`
                )}
          </div>
        )}

        <div className="tauze-field-group" style={{ marginTop: '14px' }}>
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

/** Cada cliente define os itens do checklist por tipo de máquina; sem modelo vale o padrão. */
const ModeloEditor: React.FC<{
  isOpen: boolean;
  isSaving: boolean;
  tipos: string[];
  modelos: { tipo_maquina: string; itens: { item: string; critico: boolean }[] }[];
  padrao: (tipo: string) => ItemChecklist[];
  onClose: () => void;
  onSave: (d: { tipo_maquina: string; itens: { item: string; critico: boolean }[] }) => void;
  onRestore: (tipo: string) => void;
}> = ({ isOpen, isSaving, tipos, modelos, padrao, onClose, onSave, onRestore }) => {
  const [tipo, setTipo] = useState('');
  const [itens, setItens] = useState<{ item: string; critico: boolean }[]>([]);
  const [novo, setNovo] = useState('');

  const carregar = (t: string) => {
    setTipo(t);
    const m = modelos.find((x) => x.tipo_maquina === t);
    setItens(
      m
        ? m.itens.map((i) => ({ item: i.item, critico: !!i.critico }))
        : padrao(t).map((i) => ({ item: i.item, critico: i.critico }))
    );
  };

  const personalizado = modelos.some((m) => m.tipo_maquina === tipo);

  const adicionar = () => {
    const t = novo.trim();
    if (!t) {
      return;
    }
    setItens((l) => [...l, { item: t, critico: false }]);
    setNovo('');
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!tipo) {
      toast.error('Escolha o tipo de máquina.');
      return;
    }
    if (itens.length === 0) {
      toast.error('O modelo precisa de pelo menos um item.');
      return;
    }
    onSave({ tipo_maquina: tipo, itens });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title="Modelos de checklist"
      subtitle="Defina os itens de cada tipo de máquina. Item crítico reprovado abre uma OS sozinho."
      icon={ListChecks}
      loading={isSaving}
      submitLabel="Salvar modelo"
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <div className="tauze-field-group">
          <label className="tauze-label">Tipo de máquina</label>
          <SearchableSelect
            value={tipo}
            onChange={(v: any) => carregar(v)}
            options={tipos.map((t) => ({ value: t, label: t }))}
            placeholder="Selecione o tipo..."
          />
        </div>
        {tipo && (
          <div style={{ marginTop: '12px' }}>
            {itens.map((i, idx) => (
              <div
                key={`${i.item}-${idx}`}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  padding: '8px 0',
                  borderBottom: '1px solid hsl(var(--border) / 0.5)',
                }}
              >
                <span style={{ flex: 1, fontWeight: 600, fontSize: '14px' }}>{i.item}</span>
                <label
                  style={{ display: 'flex', alignItems: 'center', gap: '4px', fontSize: '12px' }}
                >
                  <input
                    type="checkbox"
                    checked={i.critico}
                    onChange={(e) =>
                      setItens((l) =>
                        l.map((x, n) => (n === idx ? { ...x, critico: e.target.checked } : x))
                      )
                    }
                  />
                  Crítico
                </label>
                <button
                  type="button"
                  className="action-dot delete"
                  title="Remover item"
                  onClick={() => setItens((l) => l.filter((_, n) => n !== idx))}
                >
                  <Trash2 size={16} />
                </button>
              </div>
            ))}
            <div style={{ display: 'flex', gap: '8px', marginTop: '10px' }}>
              <input
                className="tauze-input"
                placeholder="Novo item (ex.: Nível do óleo hidráulico)"
                value={novo}
                onChange={(e) => setNovo(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === 'Enter') {
                    e.preventDefault();
                    adicionar();
                  }
                }}
              />
              <button type="button" className="secondary-btn" onClick={adicionar}>
                Adicionar
              </button>
            </div>
            {personalizado && (
              <button
                type="button"
                className="secondary-btn"
                style={{ marginTop: '12px' }}
                onClick={() => {
                  onRestore(tipo);
                  setItens(padrao(tipo).map((i) => ({ item: i.item, critico: i.critico })));
                }}
              >
                Restaurar modelo padrão
              </button>
            )}
          </div>
        )}
      </section>
    </SidePanel>
  );
};
