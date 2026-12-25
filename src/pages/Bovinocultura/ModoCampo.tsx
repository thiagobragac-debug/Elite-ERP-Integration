import { lerComSinal } from '../../lib/conexao';
import { DicaDePrimeiraVisita } from '../../components/Ajuda/DicaDePrimeiraVisita';
import { CabecalhoDaTarefa } from '../../components/Campo/MolduraDoCampo';
import { concordar } from '../../lib/concordar';
import { pesoDaBusca } from './buscaAnimal';
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Link, useLocation, useNavigate, useSearchParams } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { usePendenciasDeEnvio } from '../../components/OfflineSync/pendenciasContexto';
import { SituacaoDoPreparo } from '../../components/OfflineSync/SituacaoDoPreparo';
import { CampoPesar } from './components/CampoPesar';
import { CampoEscolha } from './components/CampoEscolha';
import { CampoTratar, type Manejo } from './components/CampoTratar';
import { CampoNasceu } from './components/CampoNasceu';
import { CampoApartar } from './components/CampoApartar';
import { CampoCocho } from './components/CampoCocho';
import { CampoMorreu } from './components/CampoMorreu';
import { CampoMudarPasto } from './components/CampoMudarPasto';
import { FichaDosEscolhidos } from './components/FichaDosEscolhidos';
import { CampoTrato } from './components/CampoTrato';
import { CampoControlar } from '../Haras/CampoControlar';
import { IconeMoverPasto } from './components/IconesCampo';
import { OQueFazerHoje } from '../../components/Campo/OQueFazerHoje';
import { useHojeNoCampo } from '../../hooks/useHojeNoCampo';
import type { FiltroDeHoje } from '../../lib/hojeNoCampo';
import { ICONES_DAS_TAREFAS } from '../../components/Campo/iconesDasTarefas';
import { FazendaDoCampo } from '../../components/Campo/FazendaDoCampo';
import { EsteAparelho } from '../../components/Campo/EsteAparelho';
import { useSemToqueDuplo } from '../../hooks/useSemToqueDuplo';
import { useCampoNoAparelho } from '../../hooks/useCampoNoAparelho';
import { TAREFAS_DO_CAMPO, type TarefaDoCampo } from '../../constants/tarefasDoCampo';
import { useTarefasDoCampo } from '../../hooks/useTarefasDoCampo';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useOfflineJobs } from '../../contexts/OfflineJobsContext';
import { supabase } from '../../lib/supabase';
import { fetchAllRows } from '../../utils/supabasePaging';
import { listaComCache } from '../../lib/listaComCache';
import { fmtSalvoEm } from '../../lib/offlineCache';
import { CHAVES_CAMPO } from '../../lib/modoCampo';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { useTenantProfile } from '../../contexts/TenantContext';
import { comBaixaGuardada, comLoteGuardado, podeTerParido } from '../../lib/modoCampoLista';
import { comPastoGuardado } from '../../lib/moverPastoCampo';
import { hojeBrasilia } from '../../utils/date';

interface AnimalVivo {
  id: string;
  brinco?: string;
  nome?: string | null;
  brinco_eletronico?: string | null;
  status?: string;
  data_nascimento?: string | null;
  lote_id?: string | null;
  fazenda_id?: string | null;
  pasto_id?: string | null;
  sexo?: string | null;
  situacao_reprodutiva?: string | null;
  especie_id?: string | null;
  categoria?: string | null;
  peso_atual?: number | null;
}
interface LoteLeve {
  id: string;
  nome: string;
  pasto_id?: string | null;
}

/** Tarefas feitas aqui, cada uma com a sua tela (as de máquina ficam em CampoFrota). */
const NA_TELA = [
  'pesar',
  'nasceu',
  'morreu',
  'tratar',
  'apartar',
  'mover',
  'trato',
  'cocho',
  'controlar',
] as const;
type Tarefa = (typeof NA_TELA)[number];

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
  const { visita = key, hoje } = (state ?? {}) as { visita?: string; hoje?: FiltroDeHoje };
  return <Tarefas key={visita} visita={visita} daLista={hoje} />;
};

const Tarefas: React.FC<{ visita: string; daLista?: FiltroDeHoje }> = ({ visita, daLista }) => {
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const { jobs } = useOfflineJobs();
  const { semSinal } = usePendenciasDeEnvio();
  const tarefas = useTarefasDoCampo();
  const { soCampo } = useCampoNoAparelho();
  const { userProfile } = useTenantProfile();

  const [params, setParams] = useSearchParams();
  const pedida = params.get('tarefa');
  const tarefa = NA_TELA.find((t) => t === pedida) ?? null;
  const [escolhidos, setEscolhidos] = useState<AnimalVivo[]>([]);
  const [mae, setMae] = useState<AnimalVivo | null>(null);
  const varios = tarefa === 'tratar' || tarefa === 'apartar';
  // a página pode ser recarregada na segunda etapa, já sem os escolhidos: volta para a escolha
  const etapa = Number(params.get('etapa') ?? 1);
  // em Pesar o animal abre num campo de digitar, sem nada para tocar sem querer, e a pressa é a regra
  const semToqueDuplo = useSemToqueDuplo(tarefa === 'pesar' ? tarefa : `${tarefa}:${etapa}`);
  const indoPara = useRef(etapa);
  const [manejo, setManejo] = useState<Manejo | null>(null);
  useEffect(() => {
    indoPara.current = etapa;
  }, [etapa]);
  // página recarregada no meio da tarefa: nada está escolhido, então volta de vez para a primeira etapa
  const [recarregada] = useState(etapa > 1);
  useEffect(() => {
    if (recarregada && tarefa) {
      setParams({ tarefa }, { replace: true, state: { visita } });
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps -- só ao abrir
  }, []);
  const escolheAnimal = varios || tarefa === 'morreu';
  const naSegunda = escolheAnimal && etapa === 2 && escolhidos.length > 0;
  const comMae = tarefa === 'nasceu' && etapa === 2 && mae ? mae : null;
  const escolhe = (tarefa === 'nasceu' && !comMae) || (escolheAnimal && !naSegunda);
  const [busca, setBusca] = useState('');
  // aberta por uma linha de "O que fazer hoje": só os animais dela, já no lote quando é um só
  const [filtro, setFiltro] = useState<FiltroDeHoje | null>(daLista ?? null);
  // continua valendo com todos os animais à mostra: a dose dada a quem não estava na lista também conta
  const [itemDoDia] = useState(daLista?.item);
  const [loteId, setLoteId] = useState(daLista?.loteId ?? '');
  const [lidos, setAnimais] = useState<AnimalVivo[]>([]);
  const animais = useMemo(() => comLoteGuardado(lidos, jobs), [lidos, jobs]);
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
                    'id, brinco, nome, brinco_eletronico, status, data_nascimento, lote_id, pasto_id, fazenda_id, especie_id, categoria, sexo, situacao_reprodutiva, peso_atual'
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
    if (escolhe || tarefa === 'mover') {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carga ao abrir a escolha do animal
      void carregarLista();
    }
  }, [escolhe, tarefa, carregarLista, semSinal]);

  const usaLotes = escolhe || varios || tarefa === 'pesar' || tarefa === 'mover';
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
    const doDia = filtro && new Set(filtro.ids);
    const doLote = animais.filter(
      (a) =>
        (!doDia || doDia.has(a.id)) &&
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
  }, [animais, loteId, tarefa, jobs, filtro]);

  /** Mudar de pasto conta com as baixas e as trocas que ainda estão neste aparelho. */
  const nosPastos = useMemo(() => {
    const baixados = comBaixaGuardada(jobs);
    return comPastoGuardado(
      animais.filter((a) => !baixados.has(a.id)),
      jobs
    );
  }, [animais, jobs]);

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
  // toque duplo: a segunda ida para a mesma etapa pediria dois toques em Voltar
  const irPara = (n: number) => {
    if (indoPara.current !== n) {
      indoPara.current = n;
      setParams({ tarefa: String(tarefa), etapa: String(n) }, { state: { visita } });
    }
  };

  const escolher = (a: AnimalVivo) => {
    if (tarefa === 'nasceu') {
      setMae(a);
      irPara(2);
      return;
    }
    if (tarefa === 'morreu') {
      setEscolhidos([a]);
      irPara(2);
      return;
    }
    setEscolhidos((p) =>
      p.some((x) => x.id === a.id) ? p.filter((x) => x.id !== a.id) : [...p, a]
    );
  };

  /** O servidor só muda de lote quem está ativo: o de quarentena ficava para trás sem aviso. */
  const impedido = (a: AnimalVivo) =>
    tarefa === 'apartar' && a.status === 'QUARENTENA' ? 'em quarentena' : null;

  /** Bastão termina com Enter: chip ou brinco exato já escolhe o animal. */
  const lerBastao = () => {
    const t = busca.trim().toLowerCase();
    const exatos = t ? permitidos.filter((a) => pesoDaBusca(a, t) === 3) : [];
    if (exatos.length !== 1) {
      const fora = t ? animais.find((a) => pesoDaBusca(a, t) === 3) : undefined;
      if (exatos.length === 0 && fora) {
        toast.error(
          filtro && !filtro.ids.includes(fora.id)
            ? `O animal ${fora.brinco ?? busca} não está nesta lista. Toque em "Mostrar todos os animais" para usar.`
            : loteId && fora.lote_id !== loteId
              ? `O animal ${fora.brinco ?? busca} é de outro lote. Escolha "Todos os lotes" para usar.`
              : comBaixaGuardada(jobs).has(fora.id)
                ? `O animal ${fora.brinco ?? busca} já teve a baixa registrada neste aparelho.`
                : `O animal ${fora.brinco ?? busca} não pode ser a mãe: é macho ou novo demais.`
        );
        setBusca('');
      }
      return;
    }
    if (impedido(exatos[0])) {
      toast.error(
        `O animal ${exatos[0].brinco ?? busca} está em quarentena. Libere a quarentena antes de mudar de lote.`
      );
    } else if (!varios || !escolhidos.some((x) => x.id === exatos[0].id)) {
      escolher(exatos[0]);
    }
    setBusca('');
  };

  /** Vacinar e mudar de lote costumam vir em sequência: fica na tarefa, no mesmo lote, sem ninguém marcado. */
  const outrosAnimais = () => {
    const faltam = filtro?.ids.filter((id) => !escolhidos.some((a) => a.id === id));
    if (filtro && faltam?.length === 0) {
      // acabou a linha do dia: volta para ver a próxima
      voltar();
      return;
    }
    setFiltro(filtro && { ...filtro, ids: faltam ?? [] });
    setEscolhidos([]);
    setBusca('');
    setParams({ tarefa: String(tarefa) }, { replace: true, state: { visita } });
  };

  // já busca agora, para a linha feita não estar lá quando a pessoa voltar ao início
  const atualizarHoje = () =>
    void queryClient.invalidateQueries({ queryKey: ['campoHoje'], refetchType: 'all' });

  const invalidar = () => {
    ['report', 'pesagens', 'animais'].forEach((k) =>
      queryClient.invalidateQueries({ queryKey: [k] })
    );
    atualizarHoje();
  };

  if (tarefa === 'pesar') {
    return (
      <div className="campo" {...semToqueDuplo}>
        <CampoPesar
          tenantId={activeTenantId}
          farmId={activeFarmId}
          isGlobalMode={isGlobalMode}
          lotes={lotes}
          etapa={etapa}
          onAbrir={() => irPara(2)}
          onVoltar={voltar}
          onSalvo={invalidar}
        />
      </div>
    );
  }

  if (tarefa === 'controlar' && tarefas.some((t) => t.id === tarefa)) {
    return (
      <div className="campo" {...semToqueDuplo}>
        <CampoControlar
          tenantId={activeTenantId}
          fazendaId={isGlobalMode ? null : activeFarmId}
          titulo={nomeDaTarefa(tarefa)}
          semSinal={semSinal}
          etapa={etapa}
          onEtapa={irPara}
          onVoltar={etapa > 1 ? () => navigate(-1) : voltar}
          onSalvo={() => {
            invalidar();
            void queryClient.invalidateQueries({ queryKey: ['haras'] });
          }}
        />
      </div>
    );
  }

  if (tarefa && tarefa !== 'controlar') {
    return (
      <div className="campo" {...semToqueDuplo}>
        <CabecalhoDaTarefa
          titulo={nomeDaTarefa(tarefa)}
          onVoltar={etapa > 1 ? () => navigate(-1) : voltar}
        >
          {naSegunda && (
            // na tela larga a ficha ao lado já diz quem são
            <span className="campo-so-celular">
              {`${concordar(`${escolhidos.length} animal(is)`)}: ${escolhidos
                .slice(0, 5)
                .map((a) => a.brinco ?? '—')
                .join(', ')}${escolhidos.length > 5 ? '…' : ''}`}
            </span>
          )}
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
            escolhidos={varios ? escolhidos : []}
            lotes={lotes}
            loteId={loteId}
            busca={busca}
            carregando={carregando}
            aviso={aviso}
            impedido={impedido}
            filtro={filtro}
            onTirarFiltro={() => {
              setFiltro(null);
              setLoteId('');
            }}
            onLote={setLoteId}
            onBusca={setBusca}
            onLeitura={lerBastao}
            onEscolher={escolher}
            onEscolhidos={setEscolhidos}
            onContinuar={() => irPara(2)}
          >
            {tarefa === 'nasceu' && (
              <button
                type="button"
                className="campo-link"
                onClick={() => navigate('/rebanho/animal?novo=nascimento')}
              >
                Não sei qual é a mãe: cadastrar só a cria
              </button>
            )}
          </CampoEscolha>
        )}
        {comMae && (
          <CampoNasceu
            tenantId={activeTenantId}
            fazendaPadrao={isGlobalMode ? null : activeFarmId}
            mae={comMae}
            loteDaMae={lotes.find((l) => l.id === comMae.lote_id)?.nome}
            brincoEmUso={(b) =>
              animais.some(
                (a) =>
                  a.fazenda_id === comMae.fazenda_id &&
                  String(a.brinco ?? '')
                    .trim()
                    .toUpperCase() === b.trim().toUpperCase()
              )
            }
            onTrocarMae={() => navigate(-1)}
            onFeito={() => {
              voltar();
              invalidar();
            }}
          />
        )}
        {naSegunda && tarefa === 'morreu' && (
          <CampoMorreu
            tenantId={activeTenantId}
            animal={escolhidos[0]}
            onFeito={() => {
              voltar();
              invalidar();
            }}
          >
            <FichaDosEscolhidos animais={escolhidos} lotes={lotes} />
          </CampoMorreu>
        )}
        {tarefa === 'mover' && (
          <CampoMudarPasto
            tenantId={activeTenantId}
            escopo={escopo}
            applyFarmFilter={applyFarmFilter}
            animais={nosPastos}
            lotes={lotes}
            carregando={carregando}
            aviso={aviso}
            semSinal={semSinal}
            etapa={etapa}
            onEtapa={irPara}
            onVoltar={() => navigate(-1)}
            onFeito={() => {
              voltar();
              invalidar();
            }}
          />
        )}
        {tarefa === 'trato' && (
          <CampoTrato
            tenantId={activeTenantId}
            fazendaId={isGlobalMode ? null : activeFarmId}
            applyFarmFilter={applyFarmFilter}
            semSinal={semSinal}
            etapa={etapa}
            onEtapa={irPara}
            onLancado={() => setParams({ tarefa: 'trato' }, { replace: true, state: { visita } })}
          />
        )}
        {tarefa === 'cocho' && (
          <CampoCocho
            tenantId={activeTenantId}
            fazendaId={isGlobalMode ? null : activeFarmId}
            etapa={etapa}
            onEtapa={irPara}
            onVoltar={() => navigate(-1)}
          />
        )}
        {naSegunda && tarefa === 'tratar' && (
          <CampoTratar
            tenantId={activeTenantId}
            fazendaPadrao={activeFarmId ?? ''}
            animais={escolhidos}
            rascunho={manejo}
            onRascunho={setManejo}
            doCalendario={itemDoDia}
            onFeito={() => {
              outrosAnimais();
              atualizarHoje();
            }}
          >
            <FichaDosEscolhidos animais={escolhidos} lotes={lotes} />
          </CampoTratar>
        )}
        {naSegunda && tarefa === 'apartar' && (
          <CampoApartar
            tenantId={activeTenantId}
            animais={escolhidos}
            lotes={lotes}
            onParte={(movidos) => setEscolhidos((p) => p.filter((a) => !movidos.includes(a.id)))}
            onFeito={() => {
              outrosAnimais();
              invalidar();
            }}
          >
            <FichaDosEscolhidos animais={escolhidos} lotes={lotes} />
          </CampoApartar>
        )}
      </div>
    );
  }

  return (
    <div className="campo campo-inicio" {...semToqueDuplo}>
      <div>
        <h1>Campo</h1>
        <SituacaoDoPreparo />
      </div>
      {soCampo && <FazendaDoCampo />}
      <HojeETarefas tarefas={tarefas} />
      <DicaDePrimeiraVisita tela="campo">
        Com sinal, o sistema guarda sozinho os dados da fazenda neste aparelho. Antes de sair da
        sede, confira no alto desta tela se aparece “Pronto sem sinal”.
      </DicaDePrimeiraVisita>
      <EsteAparelho />
    </div>
  );
};

/** A lista do dia e todas as tarefas: uma embaixo da outra no celular, lado a lado na tela larga. */
const HojeETarefas: React.FC<{ tarefas: TarefaDoCampo[] }> = ({ tarefas }) => {
  const hoje = useHojeNoCampo();
  // a lista chega e empurra os botões: o toque que já ia para um deles não pode cair em outro
  const semToqueErrado = useSemToqueDuplo(`${hoje.carregando}:${hoje.linhas.length}`);
  if (!hoje.usa) {
    return <ListaDeTarefas tarefas={tarefas} />;
  }
  return (
    <div className="campo-hoje-e-tarefas" {...semToqueErrado}>
      <OQueFazerHoje {...hoje} />
      <section className="campo-todas">
        <h2>Todas as tarefas</h2>
        <ListaDeTarefas tarefas={tarefas} />
      </section>
    </div>
  );
};

/** Todas as tarefas numa tela só, em botões grandes. */
const ListaDeTarefas: React.FC<{ tarefas: TarefaDoCampo[] }> = ({ tarefas }) => {
  if (tarefas.length === 0) {
    return (
      <p className="campo-aviso">
        Seu acesso é só de consulta. Para lançar daqui, peça a permissão ao administrador.
      </p>
    );
  }
  return (
    <ul className="campo-tarefas">
      {tarefas.map((t) => {
        const Icone = ICONES_DAS_TAREFAS[t.id];
        return (
          <li key={t.id}>
            <Link to={t.href}>
              <Icone size={28} />
              {t.title}
            </Link>
          </li>
        );
      })}
    </ul>
  );
};

export default ModoCampo;
