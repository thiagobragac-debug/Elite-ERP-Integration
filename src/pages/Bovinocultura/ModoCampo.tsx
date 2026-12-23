import { pesoDaBusca } from './buscaAnimal';
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import {
  Wifi,
  WifiOff,
  Clock3,
  Search,
  ArrowLeft,
  Syringe,
  CheckSquare,
  Square,
} from 'lucide-react';
import { resumoFila } from '../../lib/resumoFila';
import { CampoTratar } from './components/CampoTratar';
import { CampoNasceu } from './components/CampoNasceu';
import { CampoApartar } from './components/CampoApartar';
import { CampoCocho } from './components/CampoCocho';
import {
  IconeBalancaGado,
  IconeBezerro,
  IconeCocho,
  IconeMoverPasto,
  IconeObito,
  IconePorteira,
} from './components/IconesCampo';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useOfflineJobs } from '../../contexts/OfflineJobsContext';
import { supabase } from '../../lib/supabase';
import { fetchAllRows } from '../../utils/supabasePaging';
import { listaComCache } from '../../lib/listaComCache';
import { fmtSalvoEm } from '../../lib/offlineCache';
import { CHAVES_CAMPO } from '../../lib/modoCampo';
import { BatchWeightModal } from '../../components/Modals/BatchWeightModal';
import { PastureRelocateForm } from '../../components/Forms/PastureRelocateForm';
import { AnimalBaixaModal } from './components/AnimalBaixaModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { useTenantProfile } from '../../contexts/TenantContext';
import { comBaixaGuardada, podeTerParido } from '../../lib/modoCampoLista';
import { hojeBrasilia } from '../../utils/date';

interface AnimalVivo {
  id: string;
  brinco?: string;
  brinco_eletronico?: string | null;
  status?: string;
  data_nascimento?: string | null;
  lote_id?: string | null;
  fazenda_id?: string | null;
  pasto_id?: string | null;
  sexo?: string | null;
  situacao_reprodutiva?: string | null;
  peso_atual?: number | null;
}
interface LoteLeve {
  id: string;
  nome: string;
}

const MAX_NA_LISTA = 30;

/** Estado da conexão do aparelho (o navegador avisa quando cai e quando volta). */
function useOnline(): boolean {
  const [online, setOnline] = useState(() =>
    typeof navigator === 'undefined' ? true : navigator.onLine
  );
  useEffect(() => {
    const on = () => setOnline(true);
    const off = () => setOnline(false);
    window.addEventListener('online', on);
    window.addEventListener('offline', off);
    return () => {
      window.removeEventListener('online', on);
      window.removeEventListener('offline', off);
    };
  }, []);
  return online;
}

const botaoGrande: React.CSSProperties = {
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  justifyContent: 'center',
  gap: 10,
  minHeight: 132,
  padding: 16,
  borderRadius: 18,
  border: '1px solid hsl(var(--border))',
  background: 'hsl(var(--bg-secondary))',
  color: 'inherit',
  fontSize: 20,
  fontWeight: 800,
  cursor: 'pointer',
};

/**
 * Modo Campo (REB-45, BOV-A-11): ações grandes para o celular, uma coluna só, sem jargão.
 * Pesar e Mover abrem os painéis de sempre; Morreu escolhe o animal pelo brinco (lista guardada no aparelho)
 * e abre a baixa; Nasceu registra o parto na matriz e já cadastra a cria (REP-01). Sem sinal, o que for registrado fica guardado e sobe sozinho.
 */
export const ModoCampo: React.FC = () => {
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const { jobs, pendingCount, rejectedCount, syncing, syncNow } = useOfflineJobs();
  const online = useOnline();
  const { userProfile } = useTenantProfile();

  const [pesar, setPesar] = useState(false);
  const [mover, setMover] = useState(false);
  const [tarefa, setTarefa] = useState<'nasceu' | 'morreu' | 'tratar' | 'apartar' | 'cocho' | null>(
    null
  );
  const [escolhidos, setEscolhidos] = useState<AnimalVivo[]>([]);
  const [mae, setMae] = useState<AnimalVivo | null>(null);
  const escolhe =
    (tarefa === 'nasceu' && !mae) ||
    tarefa === 'morreu' ||
    tarefa === 'tratar' ||
    tarefa === 'apartar';
  const [baixa, setBaixa] = useState<AnimalVivo[]>([]);
  const [busca, setBusca] = useState('');
  const [loteId, setLoteId] = useState('');
  const [animais, setAnimais] = useState<AnimalVivo[]>([]);
  const [lotes, setLotes] = useState<LoteLeve[]>([]);
  const [carregando, setCarregando] = useState(false);
  const [aviso, setAviso] = useState<string | null>(null);

  const escopo = isGlobalMode ? 'global' : activeFarmId;

  const carregarLista = useCallback(async () => {
    if (!activeTenantId) {
      return;
    }
    setCarregando(true);
    setAviso(null);
    try {
      let vivos: AnimalVivo[] | null = null;
      try {
        // sem rede, vai direto à cópia do aparelho (o cliente repetiria a chamada por ~15 s)
        if (navigator.onLine === false) {
          throw new Error('sem rede');
        }
        vivos = await fetchAllRows<AnimalVivo>(
          (from, to) =>
            applyFarmFilter(
              supabase
                .from('animais')
                .select(
                  'id, brinco, brinco_eletronico, status, data_nascimento, lote_id, pasto_id, fazenda_id, sexo, situacao_reprodutiva, peso_atual'
                )
                .eq('tenant_id', activeTenantId)
                .in('status', ['ATIVO', 'QUARENTENA'])
                .is('deleted_at', null)
                .order('brinco', { ascending: true })
                .order('id', { ascending: true })
            ).range(from, to) as any
        );
      } catch {
        vivos = null;
      }
      const resAnimais = await listaComCache<AnimalVivo>(
        CHAVES_CAMPO.animaisVivos(activeTenantId, escopo),
        async () => ({ data: vivos, error: vivos ? null : new Error('sem sinal') })
      );
      const resLotes = await listaComCache<LoteLeve>(
        CHAVES_CAMPO.lotes(activeTenantId, escopo),
        async () =>
          (await applyFarmFilter(
            supabase
              .from('lotes')
              .select('id, nome')
              .eq('tenant_id', activeTenantId)
              .eq('status', 'ATIVO')
          )) as any
      );
      setLotes(resLotes.data ?? []);
      if (!resAnimais.data) {
        setAnimais([]);
        setAviso(
          'Sem sinal e a lista de animais ainda não foi guardada neste aparelho. Com sinal, toque em "Preparar para o campo" no menu.'
        );
        return;
      }
      setAnimais(resAnimais.data);
      if (resAnimais.doCache && resAnimais.salvoEm) {
        setAviso(`Sem sinal: usando a lista guardada em ${fmtSalvoEm(resAnimais.salvoEm)}.`);
      }
    } finally {
      setCarregando(false);
    }
  }, [activeTenantId, escopo, applyFarmFilter]);

  useEffect(() => {
    if (escolhe) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carga ao abrir a escolha do animal
      void carregarLista();
    }
  }, [escolhe, carregarLista]);

  const filtrados = useMemo(() => {
    const t = busca.trim().toLowerCase();
    const ehPrenha = (a: AnimalVivo) => /prenh/i.test(String(a.situacao_reprodutiva ?? ''));
    const baixados = comBaixaGuardada(jobs);
    const hoje = hojeBrasilia();
    const doLote = animais.filter(
      (a) =>
        (!loteId || a.lote_id === loteId) &&
        !baixados.has(a.id) &&
        // lista antiga do aparelho pode não ter o sexo: mostra, e o servidor confere
        (tarefa !== 'nasceu' || podeTerParido(a, hoje))
    );
    if (tarefa === 'nasceu') {
      // quem está prenha aparece primeiro
      doLote.sort((x, y) => Number(ehPrenha(y)) - Number(ehPrenha(x)));
    }
    if (!t) {
      return doLote.slice(0, MAX_NA_LISTA);
    }
    return doLote
      .map((a) => ({ a, peso: pesoDaBusca(a, t) }))
      .filter((x) => x.peso > 0)
      .sort((x, y) => y.peso - x.peso)
      .map((x) => x.a)
      .slice(0, MAX_NA_LISTA);
  }, [animais, busca, loteId, tarefa, jobs]);

  if (!activeTenantId) {
    return (
      <EmptyState
        icon={IconeMoverPasto}
        title="Nenhuma fazenda aberta"
        description={
          userProfile?.role === 'SAAS_ADMIN'
            ? 'O Modo Campo registra pesagem, nascimento e morte numa fazenda, e a conta de administrador do sistema não tem nenhuma. Para usar, acesse um cliente pelo painel de clientes.'
            : 'O Modo Campo registra pesagem, nascimento e morte numa fazenda, e esta conta ainda não tem nenhuma. Cadastre a fazenda ou peça acesso ao administrador.'
        }
      />
    );
  }

  const voltar = () => {
    setTarefa(null);
    setMae(null);
    setEscolhidos([]);
    setBusca('');
  };

  const escolher = (a: AnimalVivo) => {
    if (tarefa === 'nasceu') {
      setMae(a);
      return;
    }
    if (tarefa === 'morreu') {
      setBaixa([a]);
      return;
    }
    setEscolhidos((p) =>
      p.some((x) => x.id === a.id) ? p.filter((x) => x.id !== a.id) : [...p, a]
    );
  };

  /** Bastão termina com Enter: chip ou brinco exato já escolhe o animal. */
  const lerBastao = () => {
    const t = busca.trim().toLowerCase();
    const exatos = t ? animais.filter((a) => pesoDaBusca(a, t) === 3) : [];
    if (exatos.length !== 1) {
      return;
    }
    if (!escolhidos.some((x) => x.id === exatos[0].id)) {
      escolher(exatos[0]);
    }
    setBusca('');
  };

  const invalidar = () => {
    ['report', 'pesagens', 'animais'].forEach((k) =>
      queryClient.invalidateQueries({ queryKey: [k] })
    );
  };

  return (
    <div
      style={{ maxWidth: 560, margin: '0 auto', display: 'flex', flexDirection: 'column', gap: 16 }}
    >
      <div>
        <h1 style={{ fontSize: 24, fontWeight: 800, margin: 0 }}>Modo Campo</h1>
        <p style={{ margin: '4px 0 0', fontSize: 14, color: 'hsl(var(--text-muted))' }}>
          Registre o que acontece no pasto. Sem sinal, fica guardado no aparelho e é enviado depois.
        </p>
      </div>

      <div
        role="status"
        style={{
          display: 'flex',
          flexDirection: 'column',
          gap: 6,
          padding: '12px 14px',
          borderRadius: 14,
          border: '1px solid hsl(var(--border))',
          background: 'hsl(var(--bg-secondary))',
          fontSize: 14,
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: 8, fontWeight: 700 }}>
          {online ? (
            <Wifi size={16} color="hsl(142 76% 45%)" />
          ) : (
            <WifiOff size={16} color="#f59e0b" />
          )}
          {online ? 'Com sinal' : 'Sem sinal: o que você registrar fica neste aparelho'}
        </div>
        <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          <Clock3 size={16} />
          {pendingCount === 0
            ? 'Nenhum lançamento esperando envio.'
            : `${pendingCount} ${pendingCount === 1 ? 'lançamento pendente' : 'lançamentos pendentes'} de envio (${resumoFila(jobs)}).`}
          {pendingCount > 0 && online && (
            <button
              type="button"
              onClick={() => void syncNow()}
              disabled={syncing}
              style={{
                marginLeft: 'auto',
                padding: '6px 12px',
                borderRadius: 10,
                border: '1px solid hsl(var(--border))',
                background: 'transparent',
                color: 'inherit',
                fontWeight: 700,
                cursor: 'pointer',
              }}
            >
              {syncing ? 'Enviando…' : 'Enviar agora'}
            </button>
          )}
        </div>
        {rejectedCount > 0 && (
          <div style={{ color: '#f59e0b' }}>
            {rejectedCount}{' '}
            {rejectedCount === 1 ? 'lançamento foi recusado' : 'lançamentos foram recusados'} pelo
            sistema e precisa(m) da sua atenção (ícone de pendências no menu).
          </div>
        )}
      </div>

      {tarefa === null ? (
        <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 12 }}>
          <button type="button" style={botaoGrande} onClick={() => setPesar(true)}>
            <IconeBalancaGado size={46} />
            Pesar
          </button>
          <button type="button" style={botaoGrande} onClick={() => setMover(true)}>
            <IconeMoverPasto size={46} />
            Mover de pasto
          </button>
          <button type="button" style={botaoGrande} onClick={() => setTarefa('nasceu')}>
            <IconeBezerro size={46} />
            Nasceu
          </button>
          <button type="button" style={botaoGrande} onClick={() => setTarefa('morreu')}>
            <IconeObito size={46} />
            Morreu
          </button>
          <button type="button" style={botaoGrande} onClick={() => setTarefa('tratar')}>
            <Syringe size={42} />
            Vacinar / Tratar
          </button>
          <button type="button" style={botaoGrande} onClick={() => setTarefa('apartar')}>
            <IconePorteira size={46} />
            Apartar
          </button>
          <button type="button" style={botaoGrande} onClick={() => setTarefa('cocho')}>
            <IconeCocho size={46} />
            Cocho
          </button>
        </div>
      ) : (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          <button
            type="button"
            onClick={voltar}
            style={{
              alignSelf: 'flex-start',
              display: 'flex',
              alignItems: 'center',
              gap: 6,
              padding: '8px 12px',
              borderRadius: 10,
              border: '1px solid hsl(var(--border))',
              background: 'transparent',
              color: 'inherit',
              fontWeight: 700,
              cursor: 'pointer',
            }}
          >
            <ArrowLeft size={16} /> Voltar
          </button>
          {tarefa === 'nasceu' && mae && (
            <CampoNasceu
              tenantId={activeTenantId}
              fazendaPadrao={isGlobalMode ? null : activeFarmId}
              mae={mae}
              onTrocarMae={() => setMae(null)}
              onFeito={() => {
                voltar();
                invalidar();
              }}
            />
          )}
          {tarefa === 'cocho' && (
            <CampoCocho tenantId={activeTenantId} fazendaId={isGlobalMode ? null : activeFarmId} />
          )}
          {escolhe && (
            <>
              <h2 style={{ fontSize: 18, fontWeight: 800, margin: 0 }}>
                {tarefa === 'nasceu'
                  ? 'Qual matriz pariu?'
                  : tarefa === 'morreu'
                    ? 'Qual animal morreu?'
                    : 'Quais animais?'}
              </h2>
              {aviso && (
                <div role="status" style={{ fontSize: 13, color: '#f59e0b' }}>
                  {aviso}
                </div>
              )}
              {lotes.length > 0 && (
                <select
                  className="tauze-input"
                  value={loteId}
                  onChange={(e) => setLoteId(e.target.value)}
                  aria-label="Filtrar por lote"
                  style={{ fontSize: 16, minHeight: 48 }}
                >
                  <option value="">Todos os lotes</option>
                  {lotes.map((l) => (
                    <option key={l.id} value={l.id}>
                      {l.nome}
                    </option>
                  ))}
                </select>
              )}
              <div style={{ position: 'relative' }}>
                <Search
                  size={18}
                  style={{ position: 'absolute', left: 12, top: 15, opacity: 0.6 }}
                />
                <input
                  className="tauze-input"
                  inputMode="search"
                  placeholder="Digite o brinco ou leia o chip"
                  value={busca}
                  autoFocus
                  onKeyDown={(e) => {
                    if (e.key === 'Enter') {
                      e.preventDefault();
                      lerBastao();
                    }
                  }}
                  onChange={(e) => setBusca(e.target.value)}
                  aria-label="Brinco do animal"
                  style={{ paddingLeft: 38, fontSize: 16, minHeight: 48, width: '100%' }}
                />
              </div>
              {carregando && <div style={{ fontSize: 14 }}>Carregando animais…</div>}
              {!carregando && filtrados.length === 0 && !aviso && (
                <div style={{ fontSize: 14, color: 'hsl(var(--text-muted))' }}>
                  Nenhum animal encontrado.
                </div>
              )}
              {filtrados.map((a) => (
                <button
                  key={a.id}
                  type="button"
                  onClick={() => escolher(a)}
                  aria-pressed={
                    tarefa === 'morreu' || tarefa === 'nasceu'
                      ? undefined
                      : escolhidos.some((x) => x.id === a.id)
                  }
                  style={{
                    ...botaoGrande,
                    minHeight: 56,
                    fontSize: 18,
                    flexDirection: 'row',
                    justifyContent: 'flex-start',
                    gap: 12,
                  }}
                >
                  {tarefa === 'morreu' ? (
                    <IconeObito size={22} />
                  ) : tarefa === 'nasceu' ? (
                    <IconeBezerro size={22} />
                  ) : escolhidos.some((x) => x.id === a.id) ? (
                    <CheckSquare size={20} />
                  ) : (
                    <Square size={20} />
                  )}{' '}
                  Brinco {a.brinco ?? '—'}
                  {tarefa === 'nasceu' && /prenh/i.test(String(a.situacao_reprodutiva ?? '')) && (
                    <span style={{ fontSize: 13, fontWeight: 600, opacity: 0.75 }}>prenha</span>
                  )}
                </button>
              ))}
              {tarefa === 'nasceu' && (
                <button
                  type="button"
                  onClick={() => navigate('/bovinocultura/animal?novo=nascimento')}
                  style={{
                    background: 'none',
                    border: 'none',
                    minHeight: 44,
                    color: 'hsl(var(--brand))',
                    fontWeight: 700,
                    cursor: 'pointer',
                  }}
                >
                  Não sei qual é a mãe: cadastrar só o bezerro
                </button>
              )}
              {animais.length > MAX_NA_LISTA && filtrados.length === MAX_NA_LISTA && (
                <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
                  Mostrando {MAX_NA_LISTA} animais. Digite mais do brinco para achar o seu.
                </div>
              )}
              {escolhidos.length > 0 && (
                <div style={{ fontSize: 14 }}>
                  Escolhidos: {escolhidos.map((a) => a.brinco ?? '—').join(', ')}
                </div>
              )}
              {tarefa === 'tratar' && (
                <CampoTratar
                  tenantId={activeTenantId}
                  fazendaPadrao={activeFarmId ?? ''}
                  animais={escolhidos}
                  onFeito={voltar}
                />
              )}
              {tarefa === 'apartar' && (
                <CampoApartar
                  tenantId={activeTenantId}
                  animais={escolhidos}
                  lotes={lotes}
                  onFeito={() => {
                    voltar();
                    invalidar();
                  }}
                />
              )}
            </>
          )}
        </div>
      )}

      <BatchWeightModal
        isOpen={pesar}
        onClose={() => setPesar(false)}
        // Quem fecha é o próprio painel: se o servidor recusar parte, o resumo precisa continuar na tela.
        onSaveSuccess={invalidar}
      />
      <PastureRelocateForm
        isOpen={mover}
        onClose={() => setMover(false)}
        onSubmit={() => {
          invalidar();
          setMover(false);
        }}
      />
      <AnimalBaixaModal
        isOpen={baixa.length > 0}
        onClose={() => setBaixa([])}
        animals={baixa}
        activeTenantId={activeTenantId}
        onSuccess={(n) => {
          toast.success(`Baixa registrada para ${n.toLocaleString('pt-BR')} animal(is).`);
          setBaixa([]);
          voltar();
          invalidar();
        }}
      />
    </div>
  );
};

export default ModoCampo;
