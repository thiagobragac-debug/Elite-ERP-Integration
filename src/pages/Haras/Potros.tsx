import React, { useMemo, useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { Baby, CalendarCheck, FileText, Pencil, Plus, Scale, Search, Trophy } from 'lucide-react';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { TauzeMainChart } from '../../components/Charts/TauzeMainChart';
import { BotaoExportar, type FormatoExportacao } from '../../components/DataTable/BotaoExportar';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { usePermissions } from '../../hooks/usePermissions';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { fichaDoAnimal } from '../../lib/criacaoDaRota';
import { formatDateBR, getTodayStr, somarDiasData } from '../../utils/date';
import { diaCurto } from '../../utils/haras';
import {
  curvaDoPotro,
  ETAPAS_DO_POTRO,
  idadeNoDia,
  mesPorExtenso,
  paisDoPotro,
  seloDoPotro,
  seloDoRegistro,
  type EtapaDoPotro,
  type PotroDoHaras,
} from '../../utils/harasRegistros';
import { rotuloDoMes } from '../../utils/historicoMensal';
import { DesmamaModal } from '../Bovinocultura/components/DesmamaModal';
import { exportarLista } from './exportarLista';
import { PainelDaDoma } from './PainelDaDoma';
import { Celula, Selo } from './PecasDaReproducao';
import { usePesagensDoPotro, usePotros } from './useRegistrosDoHaras';

type Aba = 'QUADRO' | 'LISTA' | 'CURVA';
const ABAS: [Aba, string][] = [
  ['QUADRO', 'Quadro'],
  ['LISTA', 'Lista'],
  ['CURVA', 'Curva de crescimento'],
];
const POR_COLUNA = 4;
const DIAS_DA_DESMAMA = 60;
const NAO_CARREGOU = 'Não foi possível carregar';
const kg = (n: number) => `${n.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg`;
const nomeDaEtapa = (e: EtapaDoPotro) => ETAPAS_DO_POTRO.find((x) => x.id === e)?.nome ?? '';

type Lancamento = { tipo: 'desmama' | 'doma'; potro: PotroDoHaras };
/** O próximo lançamento de cada etapa: é ele que muda o potro de coluna. */
const PROXIMO: Record<EtapaDoPotro, { rotulo: string; tipo: Lancamento['tipo'] }> = {
  ao_pe: { rotulo: 'Desmamar', tipo: 'desmama' },
  desmamado: { rotulo: 'Começar doma', tipo: 'doma' },
  doma: { rotulo: 'Atualizar doma', tipo: 'doma' },
  pronto: { rotulo: 'Corrigir doma', tipo: 'doma' },
};

const Indicadores: React.FC = () => {
  const hoje = getTodayStr();
  const { data, isLoading } = usePotros();
  if (isLoading) {
    return (
      <div className="next-gen-kpi-grid">
        {[0, 1, 2, 3].map((i) => (
          <KPISkeleton key={i} />
        ))}
      </div>
    );
  }
  const potros = data?.potros;
  const na = (etapa: EtapaDoPotro) => potros?.filter((p) => p.etapa === etapa) ?? [];
  const semRegistro = potros?.filter((p) => p.registro === 'falta') ?? [];
  const prazos = semRegistro.flatMap((p) => p.registro_prazo ?? []).sort();
  const vencidos = prazos.filter((d) => d < hoje).length;
  const proximo = prazos.find((d) => d >= hoje);
  const ate = somarDiasData(hoje, DIAS_DA_DESMAMA);
  const desmamas = na('ao_pe').filter((p) => p.desmama_prevista && p.desmama_prevista <= ate);
  const terminam = na('doma')
    .flatMap((p) => p.doma?.previsao ?? [])
    .filter((d) => d >= hoje)
    .sort();
  const doMes = terminam.filter((d) => d.slice(0, 7) === terminam[0].slice(0, 7)).length;
  return (
    <div className="next-gen-kpi-grid">
      <TauzeStatCard
        label="Potros no haras"
        value={potros?.length ?? '---'}
        change={potros ? `${na('ao_pe').length} ao pé da mãe` : NAO_CARREGOU}
        icon={Baby}
        color="#166534"
        sparkline={data?.serie.map((m) => ({ value: m.potros, label: rotuloDoMes(m.mes) }))}
        periodLabel="Mês a mês"
      />
      <TauzeStatCard
        label="Sem registro"
        value={potros ? semRegistro.length : '---'}
        change={
          !potros
            ? NAO_CARREGOU
            : vencidos > 0
              ? `${vencidos} fora do prazo`
              : proximo
                ? `o primeiro vence em ${diaCurto(proximo, hoje)}`
                : semRegistro.length > 0
                  ? 'sem prazo informado para a raça'
                  : 'Nenhum pedido a fazer'
        }
        icon={FileText}
        color="#b45309"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Desmamas previstas"
        value={potros ? desmamas.length : '---'}
        change={potros ? `até ${diaCurto(ate, hoje)}` : NAO_CARREGOU}
        subtitle="Conta quem ainda está ao pé da mãe e completa a idade da desmama até lá."
        icon={CalendarCheck}
        color="#1d4ed8"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Em doma"
        value={potros ? na('doma').length : '---'}
        change={
          !potros
            ? NAO_CARREGOU
            : terminam.length === 0
              ? 'Sem previsão de término'
              : `${doMes} ${doMes === 1 ? 'termina' : 'terminam'} em ${mesPorExtenso(terminam[0])}`
        }
        icon={Trophy}
        color="#7c3aed"
        periodLabel="Sem histórico"
      />
    </div>
  );
};

const Quadro: React.FC<{
  potros: PotroDoHaras[];
  aoLancar?: (l: Lancamento) => void;
}> = ({ potros, aoLancar }) => {
  const hoje = getTodayStr();
  const [abertas, setAbertas] = useState<EtapaDoPotro[]>([]);
  return (
    <div className="haras-quadro">
      {ETAPAS_DO_POTRO.map(({ id, nome, vazia }) => {
        const daEtapa = potros.filter((p) => p.etapa === id);
        const mostra = abertas.includes(id) ? daEtapa : daEtapa.slice(0, POR_COLUNA);
        const faltam = daEtapa.length - mostra.length;
        return (
          <section key={id} aria-label={nome}>
            <header>
              <h2>{nome}</h2>
              <span>{daEtapa.length}</span>
            </header>
            {daEtapa.length === 0 && <p className="haras-vazio">{vazia}</p>}
            {mostra.map((p) => (
              <article key={p.id}>
                <Celula
                  principal={
                    <strong>
                      <Link to={fichaDoAnimal(true, p.id)}>{p.nome}</Link>
                    </strong>
                  }
                  apoio={paisDoPotro(p)}
                />
                <div className="haras-quadro-linha">
                  <span>{idadeNoDia(p.data_nascimento, hoje)}</span>
                  <Selo {...seloDoPotro(p, hoje)} />
                </div>
                {aoLancar && (
                  <button
                    type="button"
                    className="glass-btn secondary haras-acao"
                    aria-label={`${PROXIMO[id].rotulo}: ${p.nome}`}
                    onClick={() => aoLancar({ tipo: PROXIMO[id].tipo, potro: p })}
                  >
                    {PROXIMO[id].rotulo}
                  </button>
                )}
              </article>
            ))}
            {faltam > 0 && (
              <button
                type="button"
                className="glass-btn secondary haras-acao"
                onClick={() => setAbertas((a) => [...a, id])}
              >
                Ver mais {faltam}
              </button>
            )}
          </section>
        );
      })}
    </div>
  );
};

const Curva: React.FC<{ potro: PotroDoHaras | undefined }> = ({ potro }) => {
  const { data, isLoading, isError, refetch } = usePesagensDoPotro(potro?.id ?? '');
  const curva = useMemo(
    () => curvaDoPotro(data ?? [], potro?.data_nascimento ?? null),
    [data, potro?.data_nascimento]
  );
  if (!potro) {
    return (
      <EmptyState
        title="Nenhum potro no haras"
        description="Registre o nascimento para acompanhar o crescimento aqui."
        icon={Baby}
      />
    );
  }
  if (isError) {
    return <FalhaAoCarregar oQue="as pesagens" aoTentar={refetch} />;
  }
  return (
    <div className="haras-pilha">
      {curva.length > 1 && (
        <section className="info-panel" aria-label={`Peso de ${potro.nome}`}>
          <div className="haras-quadro-topo">
            <div>
              <h2>Peso de {potro.nome}</h2>
              <p>
                De {kg(curva[0].peso)} a {kg(curva[curva.length - 1].peso)}, em {curva.length}{' '}
                pesagens.
              </p>
            </div>
          </div>
          <div className="haras-grafico">
            <TauzeMainChart
              data={curva.map((c) => ({ label: c.idade ?? formatDateBR(c.data), value: c.peso }))}
              color="#166534"
              height={280}
              unit=" kg"
            />
          </div>
        </section>
      )}
      <ModernTable
        data={[...curva].reverse()}
        loading={isLoading}
        columns={[
          { header: 'Dia', align: 'left' as const, accessor: (c) => formatDateBR(c.data) },
          { header: 'Idade', align: 'left' as const, accessor: (c) => c.idade ?? 'Não informada' },
          { header: 'Peso', align: 'right' as const, accessor: (c) => kg(c.peso) },
          {
            header: 'Ganho por dia',
            align: 'right' as const,
            accessor: (c) =>
              c.ganho === null
                ? 'Primeira pesagem'
                : `${c.ganho.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} kg`,
          },
        ]}
        emptyState={
          <EmptyState
            title={`Nenhuma pesagem de ${potro.nome}`}
            description="Lance o peso no Campo, em Pesar. A curva aparece com duas pesagens."
            icon={Scale}
          />
        }
      />
    </div>
  );
};

export const Potros: React.FC = () => {
  const hoje = getTodayStr();
  const navigate = useNavigate();
  const { can } = usePermissions();
  const { activeFarmId } = useFarmFilter();
  const podeEditar = can('haras', 'write') && can('bovinocultura_animais', 'write');
  const podeRegistrar = can('haras', 'write') && can('bovinocultura_reproducao', 'write');
  const [parametros, setParametros] = useSearchParams();
  const aba = ABAS.find(([id]) => id === parametros.get('tab'))?.[0] ?? 'QUADRO';
  const [busca, setBusca] = useState('');
  const [escolhido, setEscolhido] = useState('');
  const [lancamento, setLancamento] = useState<Lancamento | null>(null);
  const { data, isLoading, isError, refetch } = usePotros();
  const potros = useMemo(() => data?.potros ?? [], [data]);
  const termo = busca.trim().toLowerCase();
  const lista = useMemo(
    () =>
      potros.filter((p) =>
        [p.nome, p.brinco, p.pai_nome, p.mae_nome].some((t) => t?.toLowerCase().includes(termo))
      ),
    [potros, termo]
  );
  const daCurva = potros.find((p) => p.id === escolhido) ?? potros[0];

  const exportar = (formato: FormatoExportacao) =>
    exportarLista(
      formato,
      lista.map((p) => ({
        Potro: p.nome,
        Pai: p.pai_nome ?? '',
        Mae: p.mae_nome ?? '',
        Nascimento: p.data_nascimento ? formatDateBR(p.data_nascimento) : '',
        Idade: idadeNoDia(p.data_nascimento, hoje),
        Etapa: nomeDaEtapa(p.etapa),
        Registro: seloDoRegistro(p, hoje).texto,
        Prazo_do_registro: p.registro_prazo ? formatDateBR(p.registro_prazo) : '',
        Peso_kg: p.peso_atual ?? '',
        Domador: p.doma?.domador ?? '',
      })),
      'potros_do_haras',
      'Potros do haras'
    );

  const vazio = isError ? (
    <FalhaAoCarregar oQue="os potros" aoTentar={refetch} />
  ) : termo ? (
    <EmptyState
      title="Nenhum potro com essa busca"
      description="Confira o nome ou apague a busca para ver todos."
      icon={Search}
    />
  ) : (
    <EmptyState
      title="Nenhum potro no haras"
      description="O potro entra aqui quando você registra o nascimento ou cadastra um animal com menos de três anos na Criação."
      icon={Baby}
    />
  );

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb paths={[{ label: 'Haras', href: '/haras/plantel' }, { label: 'Potros' }]} />
          <h1 className="page-title">Potros</h1>
          <p className="page-subtitle">
            Do nascimento à doma. O potro muda de coluna quando você lança a etapa.
          </p>
        </div>
        {podeRegistrar && (
          <div className="page-actions">
            <button
              type="button"
              className="primary-btn"
              onClick={() => navigate('/haras/reproducao?novo=parto')}
            >
              <Plus size={18} />
              Registrar nascimento
            </button>
          </div>
        )}
      </header>

      <Indicadores />

      <div className="tauze-controls-row">
        <div className="tauze-tab-group" role="group" aria-label="Partes dos potros">
          {ABAS.map(([id, nome]) => (
            <button
              key={id}
              type="button"
              className={`tauze-tab-item ${aba === id ? 'active' : ''}`}
              aria-pressed={aba === id}
              onClick={() => setParametros({ tab: id }, { replace: true })}
            >
              {nome}
            </button>
          ))}
        </div>
        {aba === 'CURVA' ? (
          <div className="tauze-search-wrapper">
            <select
              className="tauze-input"
              aria-label="Potro"
              value={daCurva?.id ?? ''}
              onChange={(e) => setEscolhido(e.target.value)}
            >
              {potros.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.nome}
                </option>
              ))}
            </select>
          </div>
        ) : (
          <>
            <div className="tauze-search-wrapper">
              <Search size={18} className="s-icon" />
              <input
                type="text"
                className="tauze-search-input"
                placeholder="Buscar potro, pai ou mãe..."
                value={busca}
                onChange={(e) => setBusca(e.target.value)}
              />
            </div>
            <div className="tauze-filter-group">
              <BotaoExportar aoExportar={exportar} desabilitado={lista.length === 0} />
            </div>
          </>
        )}
      </div>

      <div className="management-content">
        {aba === 'CURVA' ? (
          isError ? (
            vazio
          ) : (
            <Curva key={daCurva?.id} potro={daCurva} />
          )
        ) : aba === 'QUADRO' ? (
          isLoading ? (
            <p className="haras-vazio">Carregando potros...</p>
          ) : lista.length === 0 ? (
            vazio
          ) : (
            <Quadro potros={lista} aoLancar={podeEditar ? setLancamento : undefined} />
          )
        ) : (
          <ModernTable
            data={lista}
            loading={isLoading}
            emptyState={vazio}
            columns={[
              {
                header: 'Potro',
                align: 'left' as const,
                accessor: (p) => (
                  <Celula
                    principal={
                      <strong>
                        <Link to={fichaDoAnimal(true, p.id)}>{p.nome}</Link>
                      </strong>
                    }
                    apoio={paisDoPotro(p)}
                  />
                ),
              },
              {
                header: 'Idade',
                align: 'left' as const,
                accessor: (p) => (
                  <Celula
                    principal={idadeNoDia(p.data_nascimento, hoje)}
                    apoio={p.data_nascimento ? formatDateBR(p.data_nascimento) : undefined}
                  />
                ),
              },
              {
                header: 'Etapa',
                align: 'left' as const,
                accessor: (p) => (
                  <Celula
                    principal={nomeDaEtapa(p.etapa)}
                    apoio={
                      p.etapa === 'ao_pe' && p.desmama_prevista
                        ? `desmama prevista em ${diaCurto(p.desmama_prevista, hoje)}`
                        : (p.doma?.domador ?? undefined)
                    }
                  />
                ),
              },
              {
                header: 'Registro',
                align: 'left' as const,
                accessor: (p) => <Selo {...seloDoRegistro(p, hoje)} />,
              },
              {
                header: 'Último peso',
                align: 'left' as const,
                accessor: (p) =>
                  p.peso_atual ? (
                    <Celula
                      principal={kg(Number(p.peso_atual))}
                      apoio={
                        p.data_ultima_pesagem ? formatDateBR(p.data_ultima_pesagem) : undefined
                      }
                    />
                  ) : (
                    'Sem pesagem'
                  ),
              },
            ]}
            actions={
              podeEditar
                ? (p) => (
                    <div className="modern-actions">
                      <button
                        type="button"
                        className="action-dot edit"
                        title={PROXIMO[p.etapa].rotulo}
                        onClick={() => setLancamento({ tipo: PROXIMO[p.etapa].tipo, potro: p })}
                      >
                        <Pencil size={18} />
                      </button>
                    </div>
                  )
                : undefined
            }
          />
        )}
      </div>

      {lancamento?.tipo === 'doma' && (
        <PainelDaDoma potro={lancamento.potro} aoFechar={() => setLancamento(null)} />
      )}
      {lancamento?.tipo === 'desmama' && (
        <DesmamaModal
          isOpen
          onClose={() => setLancamento(null)}
          corrigir={{
            id: lancamento.potro.id,
            fazendaId: lancamento.potro.fazenda_id ?? activeFarmId ?? '',
            data: hoje,
            nome: lancamento.potro.nome,
          }}
        />
      )}
    </div>
  );
};
