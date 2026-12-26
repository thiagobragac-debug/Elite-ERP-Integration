import React, { useCallback, useEffect, useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { ChevronRight } from 'lucide-react';
import { MaisDados } from '../../components/Campo/MaisDados';
import { CabecalhoDaTarefa, PeDoCampo } from '../../components/Campo/MolduraDoCampo';
import { DiaDoServico } from '../Fleet/components/DiaDoServico';
import { useOfflineJobs } from '../../contexts/OfflineJobsContext';
import { nomeDoDia } from '../../lib/campoMemoria';
import {
  comControleGuardado,
  lerAcompanhamento,
  salvarControleDaEgua,
} from '../../lib/harasControle';
import { novaChave } from '../../lib/offlineJobHandlers';
import { fmtSalvoEm } from '../../lib/offlineCache';
import { hojeBrasilia, somarDiasData } from '../../utils/date';
import {
  diaCurto,
  erroDoControle,
  passoDaEgua,
  textoDoControle,
  type Acompanhamento,
  type DadosDoControle,
  type EguaAcompanhada,
  type GaranhaoDoHaras,
  type SemenEmEstoque,
} from '../../utils/haras';
import { erroDoHaras } from './erroDoHaras';
import { CamposDoControle, controleEmBranco } from './CamposDoControle';

interface Props {
  tenantId: string;
  fazendaId: string | null;
  titulo: string;
  semSinal: boolean;
  etapa: number;
  onEtapa: (n: number) => void;
  onVoltar: () => void;
  onSalvo: () => void;
}

const MAX_NA_LISTA = 60;

const ultimoControle = (e: EguaAcompanhada, hoje: string): string => {
  if (!e.controle_data) {
    return e.cobertura_data
      ? `Coberta em ${diaCurto(e.cobertura_data, hoje)}`
      : 'Sem controle ainda';
  }
  const { principal, resto } = textoDoControle(e);
  const dia =
    e.controle_data === hoje
      ? 'Hoje'
      : e.controle_data === somarDiasData(hoje, -1)
        ? 'Ontem'
        : diaCurto(e.controle_data, hoje);
  return `${dia}: ${[principal, ...resto].join(', ').toLowerCase()}`;
};

/**
 * Controlar égua: primeiro quem tem controle para hoje, uma atrás da outra, sem voltar à lista.
 * Sem sinal usa a cópia guardada; o controle fica no aparelho e sobe sozinho.
 */
export const CampoControlar: React.FC<Props> = ({
  tenantId,
  fazendaId,
  titulo,
  semSinal,
  etapa,
  onEtapa,
  onVoltar,
  onSalvo,
}) => {
  const hoje = hojeBrasilia();
  const { jobs } = useOfflineJobs();
  const [lista, setLista] = useState<Acompanhamento | null>(null);
  const [aviso, setAviso] = useState<string | null>(null);
  const [carregando, setCarregando] = useState(true);
  const [busca, setBusca] = useState('');
  const [eguaId, setEguaId] = useState<string | null>(null);
  /** Já controladas nesta visita: a lista guardada ainda não sabe delas. */
  const [feitas, setFeitas] = useState<string[]>([]);

  const carregar = useCallback(async () => {
    const r = await lerAcompanhamento(tenantId, fazendaId);
    setCarregando(false);
    if (!r.dados) {
      setAviso(
        'Sem sinal e a lista de éguas ainda não foi guardada neste aparelho. Abra o sistema num lugar com sinal: ela é guardada sozinha.'
      );
      return;
    }
    setLista(r.dados);
    setAviso(
      r.doCache && r.salvoEm
        ? `Sem sinal: usando a lista guardada em ${fmtSalvoEm(r.salvoEm)}.`
        : null
    );
  }, [tenantId, fazendaId]);
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- carga ao abrir a tarefa
    void carregar();
  }, [carregar, semSinal]);

  const guardadas = useMemo(() => comControleGuardado(jobs), [jobs]);
  const eguas = lista?.eguas ?? [];
  const jaFoi = (e: EguaAcompanhada) => feitas.includes(e.id) || guardadas.has(e.id);
  const paraHoje = (e: EguaAcompanhada) => {
    const p = passoDaEgua(e, hoje);
    return e.ativa && !!p?.paraHoje && p.acao !== 'ultrassom' && p.acao !== 'coletar';
  };
  const deHoje = eguas.filter(paraHoje);
  const faltam = deHoje.filter((e) => !jaFoi(e));
  const egua = eguas.find((e) => e.id === eguaId) ?? null;

  const abrir = (id: string) => {
    setEguaId(id);
    setBusca('');
    onEtapa(2);
  };

  const gravou = (id: string) => {
    onSalvo();
    setFeitas((f) => [...f, id]);
    const proxima = faltam.find((e) => e.id !== id);
    if (proxima) {
      setEguaId(proxima.id);
      window.scrollTo(0, 0);
      return;
    }
    if (deHoje.length > 0) {
      toast.success('Todas as éguas de hoje foram controladas.');
    }
    onVoltar();
  };

  if (etapa === 2 && egua) {
    const posicao = deHoje.indexOf(egua);
    return (
      <>
        <CabecalhoDaTarefa titulo={titulo} onVoltar={onVoltar} />
        <Controle
          key={egua.id}
          tenantId={tenantId}
          egua={egua}
          garanhoes={lista?.garanhoes ?? []}
          semens={lista?.semens}
          posicao={posicao >= 0 ? `${posicao + 1} de ${deHoje.length}` : null}
          temProxima={faltam.some((e) => e.id !== egua.id)}
          onGravou={() => gravou(egua.id)}
        />
      </>
    );
  }

  const termo = busca.trim().toLowerCase();
  const achadas = eguas.filter((e) =>
    [e.nome, e.brinco, e.chip].some((t) => t?.toLowerCase().includes(termo))
  );
  // as de hoje no alto, depois as do acompanhamento; as já feitas e as paradas no fim
  const peso = (e: EguaAcompanhada) => (jaFoi(e) ? 3 : paraHoje(e) ? 0 : e.ativa ? 1 : 2);
  const ordenadas = [...achadas].sort((a, b) => peso(a) - peso(b));

  return (
    <>
      <CabecalhoDaTarefa titulo={titulo} onVoltar={onVoltar}>
        {lista && deHoje.length > 0
          ? faltam.length > 0
            ? `${faltam.length} ${faltam.length === 1 ? 'égua' : 'éguas'} para hoje`
            : 'Nenhuma égua para hoje'
          : null}
      </CabecalhoDaTarefa>
      <div className="campo-form campo-painel" data-escolha>
        <div className="campo-ficha">
          <label>
            Qual égua?
            <input
              className="tauze-input"
              inputMode="search"
              autoComplete="off"
              placeholder="Digite o nome ou leia o chip"
              aria-label="Nome da égua"
              value={busca}
              onChange={(e) => setBusca(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === 'Enter' && ordenadas.length === 1) {
                  e.preventDefault();
                  abrir(ordenadas[0].id);
                }
              }}
            />
          </label>
          {aviso && (
            <p role="status" className="campo-aviso" data-atencao>
              {aviso}
            </p>
          )}
          {carregando && !lista && <p className="campo-aviso">Carregando éguas…</p>}
          {lista && ordenadas.length === 0 && (
            <p className="campo-aviso">
              {termo
                ? 'Nenhuma égua com esse nome.'
                : 'Nenhuma égua vazia ou coberta na Criação do Haras.'}
            </p>
          )}
        </div>
        <div className="campo-lado">
          {ordenadas.length > 0 && (
            <ul className="campo-animais" data-duas-linhas>
              {ordenadas.slice(0, MAX_NA_LISTA).map((e) => {
                const passo = passoDaEgua(e, hoje);
                return (
                  <li key={e.id}>
                    <button type="button" onClick={() => abrir(e.id)}>
                      <span>
                        <span className="campo-brinco">{e.nome}</span>
                        <small>{ultimoControle(e, hoje)}</small>
                      </span>
                      <small>
                        {jaFoi(e) ? 'Já controlada' : e.ativa && passo ? passo.texto : 'Parada'}
                      </small>
                      <ChevronRight size={18} aria-hidden="true" />
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
          {ordenadas.length > MAX_NA_LISTA && (
            <p className="campo-aviso">
              Mostrando {MAX_NA_LISTA} de {ordenadas.length}. Digite o nome para achar a sua.
            </p>
          )}
        </div>
      </div>
    </>
  );
};

const Controle: React.FC<{
  tenantId: string;
  egua: EguaAcompanhada;
  garanhoes: GaranhaoDoHaras[];
  semens?: SemenEmEstoque[];
  posicao: string | null;
  temProxima: boolean;
  onGravou: () => void;
}> = ({ tenantId, egua, garanhoes, semens, posicao, temProxima, onGravou }) => {
  const hoje = hojeBrasilia();
  const [dados, setDados] = useState<DadosDoControle>(() => controleEmBranco(egua));
  const [dia, setDia] = useState(hoje);
  const [salvando, setSalvando] = useState(false);
  const [chave] = useState(novaChave);

  const gravar = async () => {
    const erro =
      !dia || dia > hoje
        ? 'Confira o dia: a data não pode ficar vazia nem ser futura.'
        : erroDoControle(dados, semens);
    if (erro) {
      toast.error(erro);
      return;
    }
    setSalvando(true);
    try {
      const r = await salvarControleDaEgua({ tenantId, chave, egua, data: dia, dados });
      toast.success(
        r === 'queued'
          ? `${egua.nome}: guardado neste aparelho, será enviado quando houver sinal.`
          : `Controle de ${egua.nome} gravado.`
      );
      onGravou();
    } catch (e) {
      toast.error(erroDoHaras(e), { duration: 9000 });
      setSalvando(false);
    }
  };

  return (
    <div className="campo-form campo-painel">
      <div className="campo-ficha">
        <div className="campo-animal">
          <div>
            {egua.nome}
            <small>{ultimoControle(egua, hoje)}</small>
          </div>
          {posicao && <span className="status-pill selo-do-haras neutral">{posicao}</span>}
        </div>
      </div>
      <div className="campo-acao">
        <CamposDoControle
          egua={egua}
          garanhoes={garanhoes}
          semens={semens}
          dados={dados}
          aoMudar={(mudou) => setDados((d) => ({ ...d, ...mudou }))}
        />
        <MaisDados resumo={nomeDoDia(dia)}>
          <DiaDoServico valor={dia} onChange={setDia} />
        </MaisDados>
      </div>
      <PeDoCampo>
        <button
          type="button"
          className="primary-btn"
          disabled={salvando}
          onClick={() => void gravar()}
        >
          {salvando ? 'Gravando…' : temProxima ? 'Gravar e ir para a próxima' : 'Gravar'}
        </button>
      </PeDoCampo>
    </div>
  );
};
