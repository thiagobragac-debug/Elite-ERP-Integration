import { concordar } from '../../../lib/concordar';
import React, { useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { Check, ClipboardList, Edit3, Plus, RefreshCw, Trash2 } from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { DateInput } from '../../../components/Form/DateInput';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { ehImplemento } from '../hooks/useFleetControls';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { formatDateBR, getTodayStr } from '../../../utils/date';
import { usaKm } from '../../../utils/manutencaoFrota';
import { useUsageLog, type Apontamento, type ConciliacaoLinha } from '../hooks/useUsageLog';
import { usePermissions } from '../../../hooks/usePermissions';
import { avisoCNH, useOperators } from '../hooks/useOperators';
import { PendenciasAparelho } from './PendenciasAparelho';

const ATIVIDADES = [
  'Preparo de solo',
  'Plantio',
  'Adubação e calagem',
  'Colheita',
  'Silagem',
  'Trato do gado',
  'Manutenção de pasto',
  'Manutenção de cercas',
  'Transporte de animais',
  'Transporte de insumos',
  'Outros',
];

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const num = (n: number) => n.toLocaleString('pt-BR', { maximumFractionDigits: 1 });

const mesBR = (iso: string) => {
  const [a, m] = iso.slice(0, 7).split('-');
  return `${m}/${a}`;
};

/**
 * Apontamento de uso: o que cada máquina fez, por quanto tempo e para qual pasto ou lote. O custo
 * por hora/km é o da máquina no dia do lançamento e fica gravado — o histórico não muda se o
 * custo da máquina mudar depois. O apontamento distribui custo; não altera o horímetro.
 */
export const UsageLog: React.FC = () => {
  const {
    apontamentos,
    rateio,
    opcoes,
    loading,
    saveEntry,
    isSaving,
    deleteEntry,
    conciliacao,
    fila,
    corrigirGuardado,
    recalcularSemCusto,
    recalculando,
  } = useUsageLog();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('frota', 'write');
  const podeExcluir = can('frota', 'delete');

  const [aberto, setAberto] = useState(false);
  const [emEdicao, setEmEdicao] = useState<Apontamento | null>(null);
  /** id de um apontamento guardado no aparelho que está sendo corrigido (ainda não existe no servidor) */
  const [corrigindoId, setCorrigindoId] = useState<string | null>(null);
  const [chave, setChave] = useState(0);

  const totalMes = useMemo(() => {
    const mesAtual = getTodayStr().slice(0, 7);
    return rateio.filter((r) => String(r.mes).slice(0, 7) === mesAtual);
  }, [rateio]);
  const custoMes = totalMes.reduce((a, r) => a + Number(r.custo || 0), 0);
  const horasMes = totalMes.reduce((a, r) => a + Number(r.horas || 0), 0);
  const kmMes = totalMes.reduce((a, r) => a + Number(r.km || 0), 0);
  const semCusto = rateio.reduce((a, r) => a + Number(r.sem_custo || 0), 0);

  const rateioOrdenado = useMemo(
    () =>
      [...rateio].sort(
        (a, b) => String(b.mes).localeCompare(String(a.mes)) || Number(b.custo) - Number(a.custo)
      ),
    [rateio]
  );

  const excluir = async (a: Apontamento) => {
    const ok = await confirm({
      title: 'Excluir apontamento',
      description: `${a.maquinas?.nome || 'Máquina'} · ${a.atividade} · ${formatDateBR(a.data)}. O custo deixa de ser distribuído ao pasto ou lote.`,
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      deleteEntry(a.id);
    }
  };

  return (
    <div className="usage-log">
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
          Registre o que cada máquina fez. O custo da máquina no dia, mais o do operador, fica
          gravado no apontamento e vai para os animais do pasto ou do lote.
          <strong style={{ color: 'hsl(var(--text-main))' }}>
            {' '}
            Este mês: {num(horasMes)} h{kmMes > 0 && ` · ${num(kmMes)} km`} · {brl(custoMes)}
          </strong>
        </div>
        {podeEscrever && semCusto > 0 && (
          <button
            type="button"
            className="glass-btn secondary"
            disabled={recalculando}
            title="Preenche o custo dos apontamentos lançados antes de a máquina ter custo calculado ou de referência."
            onClick={() => recalcularSemCusto()}
          >
            <RefreshCw size={16} />{' '}
            {recalculando ? 'Recalculando…' : `Recalcular ${semCusto} sem custo`}
          </button>
        )}
        {podeEscrever && (
          <button
            type="button"
            className="primary-btn"
            onClick={() => {
              setEmEdicao(null);
              setCorrigindoId(null);
              setChave((n) => n + 1);
              setAberto(true);
            }}
          >
            <Plus size={16} /> Novo apontamento
          </button>
        )}
      </div>

      {rateioOrdenado.length > 0 && (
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
            Custo de máquinas por pasto e lote
          </div>
          <table style={{ width: '100%', fontSize: '12px', borderCollapse: 'collapse' }}>
            <thead>
              <tr style={{ textAlign: 'left', color: 'hsl(var(--text-muted))' }}>
                <th style={{ padding: '8px 14px' }}>Mês</th>
                <th>Destino</th>
                <th style={{ textAlign: 'right' }}>Horas</th>
                <th style={{ textAlign: 'right' }}>km</th>
                <th style={{ textAlign: 'right', padding: '8px 14px' }}>Custo</th>
              </tr>
            </thead>
            <tbody>
              {rateioOrdenado.map((r, i) => (
                <tr
                  key={`${r.mes}-${r.destino_tipo}-${r.destino_id}-${i}`}
                  style={{ borderTop: '1px solid hsl(var(--border))' }}
                >
                  <td style={{ padding: '8px 14px' }}>{mesBR(String(r.mes))}</td>
                  <td>
                    <strong>{r.destino_nome}</strong>{' '}
                    <span style={{ color: 'hsl(var(--text-muted))' }}>
                      {r.destino_tipo === 'LOTE'
                        ? '(lote)'
                        : r.destino_tipo === 'PASTO'
                          ? '(pasto)'
                          : ''}
                    </span>
                  </td>
                  <td style={{ textAlign: 'right' }}>{r.horas ? num(Number(r.horas)) : '—'}</td>
                  <td style={{ textAlign: 'right' }}>{r.km ? num(Number(r.km)) : '—'}</td>
                  <td style={{ textAlign: 'right', padding: '8px 14px', fontWeight: 700 }}>
                    {brl(Number(r.custo))}
                    {Number(r.sem_custo) > 0 && (
                      <span
                        title="O custo da máquina nesses apontamentos ficou fora da soma. Preencha o custo de referência no cadastro da máquina e use Recalcular."
                        style={{ color: '#b45309', marginLeft: '6px' }}
                      >
                        ⚠ {r.sem_custo} sem custo
                      </span>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {fila.total > 0 && (
        <PendenciasAparelho
          rotulo="apontamento(s)"
          linhas={fila.itens.map((i) => ({
            id: i.id,
            titulo: `${opcoes.maquinas.find((m) => m.id === (i.registro as any).maquina_id)?.nome || 'Máquina'} · ${String((i.registro as any).atividade || '')}`,
            detalhe: `${formatDateBR(String((i.registro as any).data))} · ${num(Number((i.registro as any).uso))} ${usaKm(opcoes.maquinas.find((m) => m.id === (i.registro as any).maquina_id)?.tipo_medidor) ? 'km' : 'h'}`,
            guardadoEm: i.guardadoEm,
            recusado: i.situacao === 'RECUSADO',
            motivo: i.ultimoErro,
            tentativas: i.tentativas,
          }))}
          onReenviar={(id) => (id ? fila.reenviarUm(id) : fila.enviarTudo())}
          onDescartar={fila.descartar}
          onCorrigir={(id) => {
            const it = fila.itens.find((x) => x.id === id);
            if (!it) {
              return;
            }
            const r: any = it.registro;
            const m = opcoes.maquinas.find((x) => x.id === r.maquina_id);
            setCorrigindoId(id);
            setEmEdicao({
              ...r,
              maquinas: { nome: m?.nome || 'Máquina', tipo_medidor: m?.tipo_medidor || null },
            } as Apontamento);
            setChave((n) => n + 1);
            setAberto(true);
          }}
        />
      )}

      <ConciliacaoMensal linhas={conciliacao} />

      <ModernTable
        data={apontamentos}
        loading={loading}
        hideHeader={true}
        emptyState={
          <EmptyState
            title="Nenhum apontamento"
            description="Registre o uso das máquinas para saber quanto cada pasto e cada lote custou em maquinário."
            actionLabel={podeEscrever ? 'Novo apontamento' : undefined}
            onAction={
              podeEscrever
                ? () => {
                    setEmEdicao(null);
                    setCorrigindoId(null);
                    setChave((n) => n + 1);
                    setAberto(true);
                  }
                : undefined
            }
            icon={ClipboardList}
          />
        }
        columns={[
          {
            header: 'Data',
            accessor: (a: Apontamento) => (
              <span style={{ fontSize: '12px' }}>{formatDateBR(a.data)}</span>
            ),
            align: 'center' as const,
          },
          {
            header: 'Máquina',
            accessor: (a: Apontamento) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'left' }}>
                <span style={{ fontWeight: 800 }}>{a.maquinas?.nome || '—'}</span>
                {a.operador && (
                  <span className="sub-meta" style={{ fontSize: '10px' }}>
                    {a.operador}
                  </span>
                )}
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'Atividade',
            accessor: (a: Apontamento) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'left' }}>
                <span style={{ fontWeight: 600 }}>{a.atividade}</span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {a.lotes?.nome ? `Lote ${a.lotes.nome}` : ''}
                  {a.lotes?.nome && a.pastos?.nome ? ' · ' : ''}
                  {a.pastos?.nome ? `Pasto ${a.pastos.nome}` : ''}
                  {!a.lotes?.nome && !a.pastos?.nome ? 'Sem pasto ou lote' : ''}
                </span>
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'Uso',
            accessor: (a: Apontamento) => (
              <span style={{ fontWeight: 700 }}>
                {num(Number(a.uso))} {usaKm(a.maquinas?.tipo_medidor) ? 'km' : 'h'}
              </span>
            ),
            align: 'center' as const,
          },
          {
            header: 'Custo',
            accessor: (a: Apontamento) =>
              a.custo_total === null ? (
                <span
                  className="sub-meta"
                  title="A máquina ainda não tem custo por hora calculado."
                >
                  sem custo
                </span>
              ) : (
                <span
                  style={{ fontWeight: 700 }}
                  title={`Máquina: ${brl(Number(a.custo_total))} (${brl(Number(a.custo_unitario))} por ${usaKm(a.maquinas?.tipo_medidor) ? 'km' : 'hora'}) · Operador: ${brl(Number(a.custo_operador || 0))}`}
                >
                  {brl(Number(a.custo_total) + Number(a.custo_operador || 0))}
                  {a.custo_origem === 'REFERENCIA' && <span className="sub-meta"> estimado</span>}
                </span>
              ),
            align: 'center' as const,
          },
        ]}
        actions={(a: Apontamento) => (
          <div className="modern-actions">
            {podeEscrever && (
              <button
                className="action-dot edit"
                title="Editar"
                onClick={() => {
                  setEmEdicao(a);
                  setCorrigindoId(null);
                  setChave((n) => n + 1);
                  setAberto(true);
                }}
              >
                <Edit3 size={18} />
              </button>
            )}
            {podeExcluir && (
              <button className="action-dot delete" title="Excluir" onClick={() => excluir(a)}>
                <Trash2 size={18} />
              </button>
            )}
          </div>
        )}
      />

      <UsageForm
        key={`ap-${chave}`}
        isOpen={aberto}
        item={emEdicao}
        opcoes={opcoes}
        isSaving={isSaving}
        onClose={() => {
          setAberto(false);
          setCorrigindoId(null);
        }}
        onSubmit={(d) => {
          if (corrigindoId) {
            corrigirGuardado(corrigindoId, d)
              .then(() => {
                setCorrigindoId(null);
                setAberto(false);
              })
              .catch((err) => toast.error(`Não foi enviado: ${err?.message || 'sem conexão'}`));
            return;
          }
          saveEntry(d, { onSuccess: () => setAberto(false) });
        }}
      />
    </div>
  );
};

interface UsageFormProps {
  isOpen: boolean;
  item: Apontamento | null;
  opcoes: { maquinas: any[]; pastos: any[]; lotes: any[] };
  isSaving: boolean;
  onClose: () => void;
  onSubmit: (d: import('../hooks/useUsageLog').DadosApontamento) => void;
}

const UsageForm: React.FC<UsageFormProps> = ({
  isOpen,
  item,
  opcoes,
  isSaving,
  onClose,
  onSubmit,
}) => {
  const { ativos: operadoresAtivos } = useOperators();
  const [maquinaId, setMaquinaId] = useState(item?.maquina_id || '');
  const [data, setData] = useState(item?.data || getTodayStr());
  const [uso, setUso] = useState(item ? String(item.uso) : '');
  const [atividade, setAtividade] = useState(item?.atividade || '');
  const [pastoId, setPastoId] = useState(item?.pasto_id || '');
  const [loteId, setLoteId] = useState(item?.lote_id || '');
  const [operador, setOperador] = useState(item?.operador || '');
  const [observacao, setObservacao] = useState(item?.observacao || '');
  const [horasOperador, setHorasOperador] = useState(
    item?.horas_operador != null ? String(item.horas_operador) : ''
  );
  const [custo, setCusto] = useState('');
  const [implementoId, setImplementoId] = useState(item?.implemento_id || '');
  const [medIni, setMedIni] = useState(
    item?.medidor_inicial != null ? String(item.medidor_inicial) : ''
  );
  const [medFim, setMedFim] = useState(
    item?.medidor_final != null ? String(item.medidor_final) : ''
  );
  const motorizadas = opcoes.maquinas.filter((m) => !ehImplemento(m));
  const implementos = opcoes.maquinas.filter((m) => ehImplemento(m));

  const maquina = opcoes.maquinas.find((m) => m.id === maquinaId);
  const emKm = item ? usaKm(item.maquinas?.tipo_medidor) : usaKm(maquina?.tipo_medidor);
  const un = emKm ? 'km' : 'h';
  const leituraAtual = maquina
    ? Number(emKm ? maquina.quilometragem_atual : maquina.horimetro_atual) || 0
    : null;
  const comMedidor = medIni !== '' && medFim !== '';
  const usoPeloMedidor = comMedidor ? Number(medFim) - Number(medIni) : null;

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if ((medIni === '') !== (medFim === '')) {
      toast.error(
        `Informe o ${emKm ? 'hodômetro' : 'horímetro'} inicial e o final, ou deixe os dois em branco e digite o uso.`
      );
      return;
    }
    if (comMedidor && !(Number(medFim) > Number(medIni))) {
      toast.error('A leitura final precisa ser maior que a inicial.');
      return;
    }
    const u = comMedidor ? Number(medFim) - Number(medIni) : Number(uso);
    if (!maquinaId) {
      toast.error('Selecione a máquina.');
      return;
    }
    if (!(u > 0)) {
      toast.error(`Informe o uso em ${emKm ? 'quilômetros' : 'horas'} (maior que zero).`);
      return;
    }
    if (!emKm && u > 24) {
      toast.error('Um dia tem no máximo 24 horas.');
      return;
    }
    if (!atividade.trim()) {
      toast.error('Informe a atividade realizada.');
      return;
    }
    if (!data || data > getTodayStr()) {
      toast.error('Informe uma data que não esteja no futuro.');
      return;
    }
    const ho = horasOperador === '' ? null : Number(horasOperador);
    if (emKm && operador && ho !== null && !(ho >= 0 && ho <= 24)) {
      toast.error('As horas do motorista vão de 0 a 24.');
      return;
    }
    const c = custo === '' ? null : Number(custo);
    if (c !== null && !(c >= 0)) {
      toast.error('O custo por hora/km não pode ser negativo.');
      return;
    }
    onSubmit({
      id: item?.id,
      maquina_id: maquinaId,
      data,
      uso: u,
      medidor_inicial: comMedidor ? Number(medIni) : null,
      medidor_final: comMedidor ? Number(medFim) : null,
      atividade,
      pasto_id: pastoId || null,
      lote_id: loteId || null,
      implemento_id: implementoId || null,
      operador: operador || null,
      observacao: observacao || null,
      ...(emKm || item?.horas_operador != null
        ? { horas_operador: emKm && operador ? ho : null }
        : {}),
      custo_unitario: c,
    });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title={item ? 'Editar apontamento' : 'Novo apontamento de uso'}
      subtitle="O que a máquina fez, por quanto tempo e para onde."
      icon={ClipboardList}
      loading={isSaving}
      submitLabel={item ? 'Salvar alterações' : 'Apontar uso'}
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Máquina</label>
            {item ? (
              <input className="tauze-input" value={item.maquinas?.nome || ''} readOnly disabled />
            ) : (
              <SearchableSelect
                value={maquinaId}
                onChange={(v: any) => setMaquinaId(v)}
                options={motorizadas.map((m) => ({ value: m.id, label: m.nome }))}
                placeholder="Selecione a máquina..."
              />
            )}
            {!item && motorizadas.find((m) => m.id === maquinaId)?.status === 'broken' && (
              <div className="tauze-field-hint" role="alert" style={{ color: '#b91c1c' }}>
                Esta máquina está Quebrada. Se foi reprovada no checklist, não recebe apontamento da
                data da reprovação em diante até a ordem de serviço ser concluída ou alguém liberar.
              </div>
            )}
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Data</label>
            <DateInput max={getTodayStr()} value={data} onChange={(e) => setData(e.target.value)} />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              {emKm ? 'Hodômetro' : 'Horímetro'} inicial (opcional)
            </label>
            <CampoNumero
              casas={1}
              min="0"
              placeholder={
                leituraAtual ? `Leitura atual: ${leituraAtual.toLocaleString('pt-BR')}` : ''
              }
              value={medIni}
              onChange={(e) => setMedIni(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              {emKm ? 'Hodômetro' : 'Horímetro'} final (opcional)
            </label>
            <CampoNumero
              casas={1}
              min="0"
              value={medFim}
              onChange={(e) => setMedFim(e.target.value)}
            />
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Uso ({un})</label>
            <CampoNumero
              casas={2}
              min="0"
              placeholder={emKm ? 'Ex.: 80' : 'Ex.: 6,5'}
              value={
                usoPeloMedidor !== null && usoPeloMedidor > 0
                  ? String(Math.round(usoPeloMedidor * 100) / 100)
                  : uso
              }
              readOnly={comMedidor}
              onChange={(e) => setUso(e.target.value)}
            />
            {comMedidor && (
              <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                Calculado pelas leituras. O medidor da máquina avança até a leitura final.
              </span>
            )}
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Atividade</label>
            <SearchableSelect
              value={atividade}
              onChange={(v: any) => setAtividade(v)}
              options={ATIVIDADES.map((a) => ({ value: a, label: a }))}
              creatable={true}
              placeholder="Selecione ou digite..."
            />
          </div>
          {implementos.length > 0 && (
            <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
              <label className="tauze-label">Implemento acoplado (opcional)</label>
              <SearchableSelect
                value={implementoId}
                onChange={(v: any) => setImplementoId(v)}
                options={[
                  { value: '', label: 'Nenhum' },
                  ...implementos.map((i) => ({ value: i.id, label: i.nome })),
                ]}
              />
            </div>
          )}
          <div className="tauze-field-group">
            <label className="tauze-label">Pasto (opcional)</label>
            <SearchableSelect
              value={pastoId}
              onChange={(v: any) => setPastoId(v)}
              options={[
                { value: '', label: 'Nenhum' },
                ...opcoes.pastos.map((p) => ({ value: p.id, label: p.nome })),
              ]}
            />
          </div>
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
          <div
            className="tauze-field-hint"
            style={{ gridColumn: '1 / -1', fontSize: '12px', color: 'hsl(var(--text-muted))' }}
          >
            Com lote e pasto juntos, o custo vai para o lote. Sem nenhum dos dois, fica como custo
            geral da frota.
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Operador (opcional)</label>
            <SearchableSelect
              value={operador}
              onChange={(v: any) => {
                setOperador(v);
                const aviso = avisoCNH(operadoresAtivos.find((o) => o.nome === v));
                if (aviso) {
                  toast(aviso, { icon: '⚠️' });
                }
              }}
              options={[
                { value: '', label: 'Nenhum' },
                ...operadoresAtivos.map((o) => ({ value: o.nome, label: o.nome })),
              ]}
              creatable={true}
              placeholder="Selecione ou digite..."
            />
          </div>
          {emKm && operador && (
            <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
              <label className="tauze-label" htmlFor="horas-motorista">
                Horas do motorista (opcional)
              </label>
              <CampoNumero
                id="horas-motorista"
                casas={1}
                min="0"
                max="24"
                placeholder="Ex.: 6"
                value={horasOperador}
                onChange={(e) => setHorasOperador(e.target.value)}
              />
              <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                Em veículo de km, é o que soma a mão de obra. Em branco, entra só o custo do
                veículo.
              </span>
            </div>
          )}
          {!item && (
            <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
              <label className="tauze-label">
                Custo por {emKm ? 'km' : 'hora'} (R$) — só se a máquina ainda não tem custo
                calculado
              </label>
              <CampoNumero
                casas={2}
                min="0"
                placeholder="Deixe em branco para usar o custo da máquina"
                value={custo}
                onChange={(e) => setCusto(e.target.value)}
              />
            </div>
          )}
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

/** Horas (ou km) medidas × apontadas e custo real × distribuído, por máquina e por mês (FRO-10). */
const ConciliacaoMensal: React.FC<{ linhas: ConciliacaoLinha[] }> = ({ linhas }) => {
  const meses = useMemo(
    () =>
      Array.from(new Set(linhas.map((l) => String(l.mes).slice(0, 7))))
        .sort()
        .reverse(),
    [linhas]
  );
  const [mes, setMes] = useState('');
  const mesAtivo = mes && meses.includes(mes) ? mes : meses[0] || '';
  const doMes = linhas.filter(
    (l) =>
      String(l.mes).slice(0, 7) === mesAtivo &&
      (l.uso_medido > 0 || l.custo_real > 0 || l.uso_apontado > 0)
  );
  if (meses.length === 0 || doMes.length === 0) {
    return null;
  }
  const semDono = doMes.filter((l) => l.sem_dono).length;
  const un = (l: ConciliacaoLinha) => (l.usa_km ? 'km' : 'h');

  return (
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
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: '10px',
          padding: '10px 14px',
          fontWeight: 800,
          fontSize: '13px',
          background: 'hsl(var(--bg-main))',
        }}
      >
        Conciliação do mês: medido pelo medidor × apontado
        {semDono > 0 && (
          <span style={{ color: '#b45309', fontWeight: 700 }}>
            {concordar(`⚠ ${semDono} máquina(s) com mais de 10% do uso sem apontamento`)}
          </span>
        )}
        <select
          className="tauze-input"
          style={{ marginLeft: 'auto', width: 'auto' }}
          value={mesAtivo}
          onChange={(e) => setMes(e.target.value)}
        >
          {meses.map((m) => (
            <option key={m} value={m}>
              {mesBR(m)}
            </option>
          ))}
        </select>
      </div>
      <table style={{ width: '100%', fontSize: '12px', borderCollapse: 'collapse' }}>
        <thead>
          <tr style={{ textAlign: 'left', color: 'hsl(var(--text-muted))' }}>
            <th style={{ padding: '8px 14px' }}>Máquina</th>
            <th style={{ textAlign: 'right' }}>Medido</th>
            <th style={{ textAlign: 'right' }}>Apontado</th>
            <th style={{ textAlign: 'right' }}>Não apontado</th>
            <th style={{ textAlign: 'right' }}>Custo real</th>
            <th style={{ textAlign: 'right' }}>Distribuído</th>
            <th style={{ textAlign: 'right', padding: '8px 14px' }}>Não distribuído</th>
          </tr>
        </thead>
        <tbody>
          {doMes.map((l) => (
            <tr
              key={`${l.maquina_id}-${l.mes}`}
              style={{ borderTop: '1px solid hsl(var(--border))' }}
            >
              <td style={{ padding: '8px 14px', fontWeight: 700 }}>{l.maquina_nome}</td>
              <td style={{ textAlign: 'right' }}>
                {num(Number(l.uso_medido))} {un(l)}
              </td>
              <td style={{ textAlign: 'right' }}>
                {num(Number(l.uso_apontado))} {un(l)}
              </td>
              <td style={{ textAlign: 'right' }}>
                {num(Number(l.nao_apontado))} {un(l)}
                {l.nao_apontado_pct !== null && ` (${num(Number(l.nao_apontado_pct))}%)`}
                {l.sem_dono && (
                  <span
                    title="Mais de 10% do uso medido neste mês não foi apontado: esse custo fica sem pasto ou lote."
                    style={{
                      marginLeft: '6px',
                      color: '#b45309',
                      background: 'rgba(245,158,11,0.15)',
                      padding: '2px 8px',
                      borderRadius: '20px',
                      fontWeight: 700,
                    }}
                  >
                    sem dono
                  </span>
                )}
              </td>
              <td style={{ textAlign: 'right' }}>{brl(Number(l.custo_real))}</td>
              <td style={{ textAlign: 'right' }}>{brl(Number(l.custo_distribuido))}</td>
              <td style={{ textAlign: 'right', padding: '8px 14px', fontWeight: 700 }}>
                {brl(Number(l.diferenca))}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      <div style={{ padding: '8px 14px', fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
        Medido = maior menos menor leitura do mês (abastecimentos, oficina, checklists e
        apontamentos). Custo real = combustível + oficina + depreciação por uso. A diferença não é
        rateada sozinha: fica visível para você decidir.
      </div>
    </div>
  );
};
