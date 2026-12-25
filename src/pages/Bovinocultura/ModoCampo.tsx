import { lerComSinal } from '../../lib/conexao';
import { DicaDePrimeiraVisita } from '../../components/Ajuda/DicaDePrimeiraVisita';
import { CabecalhoDaTarefa } from '../../components/Campo/MolduraDoCampo';
import { concordar } from '../../lib/concordar';
import { pesoDaBusca } from './buscaAnimal';
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { Link, useLocation, useNavigate, useSearchParams } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { Fuel, Syringe, Tractor, Wheat } from 'lucide-react';
import { usePendenciasDeEnvio } from '../../components/OfflineSync/pendenciasContexto';
import { SituacaoDoPreparo } from '../../components/OfflineSync/SituacaoDoPreparo';
import { CampoPesar } from './components/CampoPesar';
import { CampoEscolha } from './components/CampoEscolha';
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
import {
  TAREFAS_DO_CAMPO,
  type IdTarefaDoCampo,
  type TarefaDoCampo,
} from '../../constants/tarefasDoCampo';
import { useTarefasDoCampo } from '../../hooks/useTarefasDoCampo';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useOfflineJobs } from '../../contexts/OfflineJobsContext';
import { supabase } from '../../lib/supabase';
import { fetchAllRows } from '../../utils/supabasePaging';
import { listaComCache } from '../../lib/listaComCache';
import { fmtSalvoEm } from '../../lib/offlineCache';
import { CHAVES_CAMPO } from '../../lib/modoCampo';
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
  especie_id?: string | null;
  peso_atual?: number | null;
}
interface LoteLeve {
  id: string;
  nome: string;
}

/** Tarefas feitas nesta tela; "mover" abre o painel de sempre, e as outras têm tela própria. */
const NA_TELA = ['pesar', 'nasceu', 'morreu', 'tratar', 'apartar', 'cocho'] as const;
type Tarefa = (typeof NA_TELA)[number];

const ICONES: Record<IdTarefaDoCampo, React.ComponentType<{ size?: number }>> = {
  pesar: IconeBalancaGado,
  tratar: Syringe,
  apartar: IconePorteira,
  mover: IconeMoverPasto,
  nasceu: IconeBezerro,
  morreu: IconeObito,
  trato: Wheat,
  cocho: IconeCocho,
  abastecer: Fuel,
  maquina: Tractor,
};
const nomeDaTarefa = (id: Tarefa) => TAREFAS_DO_CAMPO.find((t) => t.id === id)?.title ?? '';

/**
 * Campo (REB-45, BOV-A-11): o que se registra no curral e no pasto pelo celular. Uma decisão por tela: a
 * tarefa, depois os animais, depois o que fazer com eles, com o botão principal sempre no pé.
 * Sem sinal, o que for registrado fica guardado no aparelho e sobe sozinho.
 */
export const ModoCampo: React.FC = () => {
  // cada visita começa limpa: o animal escolhido em "Nasceu" não pode ir para "Morreu". A segunda etapa
  // da mesma tarefa leva a visita junto, para não perder os escolhidos.
  const { key, state } = useLocation();
  const visita = (state as { visita?: string } | null)?.visita ?? key;
  return <Tarefas key={visita} visita={visita} />;
};

const Tarefas: React.FC<{ visita: string }> = ({ visita }) => {
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const { jobs } = useOfflineJobs();
  const { semSinal } = usePendenciasDeEnvio();
  const tarefas = useTarefasDoCampo();
  const { userProfile } = useTenantProfile();

  const [params, setParams] = useSearchParams();
  const pedida = params.get('tarefa');
  const mover = pedida === 'mover';
  const tarefa = NA_TELA.find((t) => t === pedida) ?? null;
  const [escolhidos, setEscolhidos] = useState<AnimalVivo[]>([]);
  const [mae, setMae] = useState<AnimalVivo | null>(null);
  const varios = tarefa === 'tratar' || tarefa === 'apartar';
  // a página pode ser recarregada na segunda etapa, já sem os escolhidos: volta para a escolha
  const naSegunda = varios && params.get('etapa') === '2' && escolhidos.length > 0;
  const escolhe = (tarefa === 'nasceu' && !mae) || tarefa === 'morreu' || (varios && !naSegunda);
  const [baixa, setBaixa] = useState<AnimalVivo[]>([]);
  const [busca, setBusca] = useState('');
  const [loteId, setLoteId] = useState('');
  const [animais, setAnimais] = useState<AnimalVivo[]>([]);
  const [lotes, setLotes] = useState<LoteLeve[]>([]);
  const [carregando, setCarregando] = useState(false);
  const [aviso, setAviso] = useState<string | null>(null);

  const escopo = isGlobalMode ? 'global' : activeFarmId;

  const carregarLotes = useCallback(async () => {
    if (!activeTenantId) {
      return;
    }
    const resLotes = await listaComCache<LoteLeve>(
      CHAVES_CAMPO.lotes(activeTenantId, escopo),
      async () =>
        (await applyFarmFilter(
          supabase
            .from('lotes')
            // as mesmas colunas do preparo do campo: a cópia é uma só, e "Mudar de pasto" usa o pasto
            .select('id, nome, status, pasto_id, fazenda_id')
            .eq('tenant_id', activeTenantId)
            .eq('status', 'ATIVO')
        )) as any
    );
    setLotes(resLotes.data ?? []);
  }, [activeTenantId, escopo, applyFarmFilter]);

  const carregarLista = useCallback(async () => {
    if (!activeTenantId) {
      return;
    }
    setCarregando(true);
    setAviso(null);
    try {
      let vivos: AnimalVivo[] | null = null;
      try {
        vivos = await lerComSinal(() =>
          fetchAllRows<AnimalVivo>(
            (from, to) =>
              applyFarmFilter(
                supabase
                  .from('animais')
                  .select(
                    'id, brinco, brinco_eletronico, status, data_nascimento, lote_id, pasto_id, fazenda_id, especie_id, sexo, situacao_reprodutiva, peso_atual'
                  )
                  .eq('tenant_id', activeTenantId)
                  .in('status', ['ATIVO', 'QUARENTENA'])
                  .is('deleted_at', null)
                  .order('brinco', { ascending: true })
                  .order('id', { ascending: true })
              ).range(from, to) as any
          )
        );
      } catch {
        vivos = null;
      }
      const resAnimais = await listaComCache<AnimalVivo>(
        CHAVES_CAMPO.animaisVivos(activeTenantId, escopo),
        async () => ({ data: vivos, error: vivos ? null : new Error('sem sinal') })
      );
      if (!resAnimais.data) {
        setAnimais([]);
        setAviso(
          'Sem sinal e a lista de animais ainda não foi guardada neste aparelho. Abra o sistema num lugar com sinal: ela é guardada sozinha.'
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
  }, [escolhe, carregarLista, semSinal]);

  const usaLotes = escolhe || varios || tarefa === 'pesar';
  useEffect(() => {
    if (usaLotes) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carga ao abrir a tarefa
      void carregarLotes();
    }
  }, [usaLotes, carregarLotes, semSinal]);

  /** Quem pode ser escolhido nesta tarefa: vale para a lista e para o bastão. */
  const permitidos = useMemo(() => {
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
    return doLote;
  }, [animais, loteId, tarefa, jobs]);

  const filtrados = useMemo(() => {
    const t = busca.trim().toLowerCase();
    if (!t) {
      return permitidos;
    }
    return permitidos
      .map((a) => ({ a, peso: pesoDaBusca(a, t) }))
      .filter((x) => x.peso > 0)
      .sort((x, y) => y.peso - x.peso)
      .map((x) => x.a);
  }, [permitidos, busca]);

  if (!activeTenantId) {
    return (
      <EmptyState
        icon={IconeMoverPasto}
        title="Nenhuma fazenda aberta"
        description={
          userProfile?.role === 'SAAS_ADMIN'
            ? 'O Campo registra pesagem, nascimento e morte numa fazenda, e a conta de administrador do sistema não tem nenhuma. Para usar, acesse um cliente pelo painel de clientes.'
            : 'O Campo registra pesagem, nascimento e morte numa fazenda, e esta conta ainda não tem nenhuma. Cadastre a fazenda ou peça acesso ao administrador.'
        }
      />
    );
  }

  const voltar = () => setParams({}, { replace: true });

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
    const exatos = t ? permitidos.filter((a) => pesoDaBusca(a, t) === 3) : [];
    if (exatos.length !== 1) {
      const fora = t ? animais.find((a) => pesoDaBusca(a, t) === 3) : undefined;
      if (exatos.length === 0 && fora) {
        toast.error(
          loteId && fora.lote_id !== loteId
            ? `O animal ${fora.brinco ?? busca} é de outro lote. Escolha "Todos os lotes" para usar.`
            : comBaixaGuardada(jobs).has(fora.id)
              ? `O animal ${fora.brinco ?? busca} já teve a baixa registrada neste aparelho.`
              : `O animal ${fora.brinco ?? busca} não pode ser a mãe: é macho ou novo demais.`
        );
        setBusca('');
      }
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

  const continuar = () => setParams({ tarefa: String(tarefa), etapa: '2' }, { state: { visita } });

  if (tarefa === 'pesar') {
    return (
      <div className="campo">
        <CampoPesar
          tenantId={activeTenantId}
          farmId={activeFarmId}
          isGlobalMode={isGlobalMode}
          lotes={lotes}
          onVoltar={voltar}
          onSalvo={invalidar}
        />
      </div>
    );
  }

  if (tarefa) {
    return (
      <div className="campo">
        <CabecalhoDaTarefa
          titulo={nomeDaTarefa(tarefa)}
          onVoltar={
            naSegunda
              ? () => navigate(-1)
              : tarefa === 'nasceu' && mae
                ? () => setMae(null)
                : voltar
          }
        >
          {naSegunda &&
            `${concordar(`${escolhidos.length} animal(is)`)}: ${escolhidos
              .slice(0, 5)
              .map((a) => a.brinco ?? '—')
              .join(', ')}${escolhidos.length > 5 ? '…' : ''}`}
        </CabecalhoDaTarefa>
        {escolhe && (
          <CampoEscolha
            pergunta={
              tarefa === 'nasceu'
                ? 'Qual matriz pariu?'
                : tarefa === 'morreu'
                  ? 'Qual animal morreu?'
                  : 'Quais animais?'
            }
            varios={varios}
            mostrarPrenhez={tarefa === 'nasceu'}
            animais={filtrados}
            escolhidos={escolhidos}
            lotes={lotes}
            loteId={loteId}
            busca={busca}
            carregando={carregando}
            aviso={aviso}
            onLote={setLoteId}
            onBusca={setBusca}
            onLeitura={lerBastao}
            onEscolher={escolher}
            onEscolhidos={setEscolhidos}
            onContinuar={continuar}
          >
            {tarefa === 'nasceu' && (
              <button
                type="button"
                className="campo-link"
                onClick={() => navigate('/rebanho/animal?novo=nascimento')}
              >
                Não sei qual é a mãe: cadastrar só o bezerro
              </button>
            )}
          </CampoEscolha>
        )}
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
        {naSegunda && tarefa === 'tratar' && (
          <CampoTratar
            tenantId={activeTenantId}
            fazendaPadrao={activeFarmId ?? ''}
            animais={escolhidos}
            onFeito={voltar}
          />
        )}
        {naSegunda && tarefa === 'apartar' && (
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
        <AnimalBaixaModal
          isOpen={baixa.length > 0}
          onClose={() => setBaixa([])}
          animals={baixa}
          activeTenantId={activeTenantId}
          onSuccess={(n) => {
            toast.success(
              concordar(`Baixa registrada para ${n.toLocaleString('pt-BR')} animal(is).`)
            );
            setBaixa([]);
            voltar();
            invalidar();
          }}
        />
      </div>
    );
  }

  return (
    <div className="campo">
      <div>
        <h1>Campo</h1>
        <SituacaoDoPreparo />
      </div>
      <ListaDeTarefas tarefas={tarefas} />
      <DicaDePrimeiraVisita tela="campo">
        Com sinal, o sistema guarda sozinho os dados da fazenda neste aparelho. Antes de sair da
        sede, confira no alto desta tela se aparece “Pronto sem sinal”.
      </DicaDePrimeiraVisita>
      <PastureRelocateForm
        isOpen={mover}
        onClose={voltar}
        onSubmit={() => {
          invalidar();
          voltar();
        }}
      />
    </div>
  );
};

/** Todas as tarefas numa tela só, agrupadas pelo lugar onde acontecem. */
const ListaDeTarefas: React.FC<{ tarefas: TarefaDoCampo[] }> = ({ tarefas }) => {
  if (tarefas.length === 0) {
    return (
      <p className="campo-aviso">
        Seu acesso é só de consulta. Para lançar daqui, peça a permissão ao administrador.
      </p>
    );
  }
  return (
    <>
      {[...new Set(tarefas.map((t) => t.grupo))].map((grupo) => {
        const doGrupo = tarefas.filter((t) => t.grupo === grupo);
        const meias = doGrupo.filter((t) => t.meia);
        return (
          <section key={grupo} className="campo-grupo">
            <h2>{grupo}</h2>
            <ul className="campo-tarefas">
              {doGrupo.map((t) => {
                const Icone = ICONES[t.id];
                // sobrou uma sem par (perfil ou plano esconde a outra): ela ocupa a linha inteira
                const semPar = meias.length % 2 === 1 && t === meias[meias.length - 1];
                return (
                  <li key={t.id} data-meia={(t.meia && !semPar) || undefined}>
                    <Link to={t.href}>
                      <Icone size={26} />
                      {t.title}
                    </Link>
                  </li>
                );
              })}
            </ul>
          </section>
        );
      })}
    </>
  );
};

export default ModoCampo;
