import React, { useMemo, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { FileText, HeartPulse, Plus } from 'lucide-react';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { TabelaResumo } from '../../components/DataTable/TabelaResumo';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { usePermissions } from '../../hooks/usePermissions';
import { fichaDoAnimal } from '../../lib/criacaoDaRota';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { diaCurto } from '../../utils/haras';
import {
  criaDe,
  partosPrevistos,
  prazosDoPainel,
  seloDoParto,
  tarefasDeHoje,
} from '../../utils/harasPainel';
import {
  contasDosPrazos,
  linhasPendentes,
  quemEnvia,
  seloDoPrazo,
} from '../../utils/harasRegistros';
import { rotuloDoMes } from '../../utils/historicoMensal';
import {
  CartaoEguasParaHoje,
  CartaoPartos,
  CartoesCarregando,
  Celula,
  NAO_CARREGOU,
  Selo,
} from './PecasDaReproducao';
import { useAcompanhamento, usePrenhezes, useResumoDaEstacao } from './useReproducaoDoHaras';
import { useRegistros } from './useRegistrosDoHaras';
import { useManejosDeHoje } from './useManejosDeHoje';

const SEM_ACESSO = 'Seu perfil não vê esta parte';
/** Tarefas à vista; o resto abre no botão, para os prazos não descerem demais na página. */
const TAREFAS_A_VISTA = 10;

/** Primeira tela do Haras: junta o que cada parte do módulo já sabe. Nada é digitado aqui. */
export const PainelDoHaras: React.FC = () => {
  const hoje = getTodayStr();
  const navigate = useNavigate();
  const { can } = usePermissions();
  const veReproducao = can('bovinocultura_reproducao', 'read');
  const veAnimais = can('bovinocultura_animais', 'read');
  const veSaude = can('bovinocultura_sanidade', 'read');
  const [todas, setTodas] = useState(false);

  const acompanhamento = useAcompanhamento(veReproducao);
  const prenhezes = usePrenhezes(veReproducao);
  const estacao = useResumoDaEstacao(veReproducao);
  const registros = useRegistros(veAnimais);
  const manejos = useManejosDeHoje(veSaude);

  const tarefas = useMemo(
    () =>
      tarefasDeHoje(
        {
          eguas: acompanhamento.data?.eguas ?? [],
          prenhezes: prenhezes.data ?? [],
          calendario: manejos.data?.calendario ?? [],
          agendados: manejos.data?.agendados ?? [],
        },
        hoje
      ),
    [acompanhamento.data, prenhezes.data, manejos.data, hoje]
  );
  const partos = useMemo(() => partosPrevistos(prenhezes.data ?? [], hoje), [prenhezes.data, hoje]);
  const pendentes = useMemo(
    () => (registros.data ? linhasPendentes(registros.data) : []),
    [registros.data]
  );
  const prazos = prazosDoPainel(pendentes, hoje);
  const c = contasDosPrazos(pendentes, hoje);

  const deHoje = [acompanhamento, prenhezes, manejos];
  const falhouHoje = deHoje.some((q) => q.isError);
  const e = estacao.data;
  const falha = veReproducao ? NAO_CARREGOU : SEM_ACESSO;
  const carregando = [...deHoje, estacao, registros].some((q) => q.isLoading);

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb paths={[{ label: 'Haras' }]} />
          <h1 className="page-title">Painel do haras</h1>
          <p className="page-subtitle">
            O que precisa ser feito hoje e o que vence nos próximos dias.
          </p>
        </div>
        {can('bovinocultura_animais', 'write') && (
          <div className="page-actions">
            <button
              type="button"
              className="primary-btn"
              onClick={() => navigate('/haras/plantel?novo=animal')}
            >
              <Plus size={18} />
              Novo animal
            </button>
          </div>
        )}
      </header>

      {carregando ? (
        <CartoesCarregando />
      ) : (
        <div className="next-gen-kpi-grid">
          <TauzeStatCard
            label="Prenhes na estação"
            value={e ? e.prenhes : '---'}
            change={
              !e
                ? falha
                : e.cobertas === 0
                  ? 'Sem coberturas na estação'
                  : `de ${e.cobertas} ${e.cobertas === 1 ? 'coberta' : 'cobertas'} na estação`
            }
            subtitle="A estação conta de 1º de julho a 30 de junho. As barras mostram quantas éguas cobertas em cada mês ficaram prenhes."
            icon={HeartPulse}
            color="#1d4ed8"
            sparkline={(e?.serie ?? []).map((m) => ({
              value: m.prenhes,
              label: rotuloDoMes(m.mes),
            }))}
            periodLabel="Mês a mês"
          />
          <CartaoEguasParaHoje eguas={acompanhamento.data?.eguas} falha={falha} />
          <CartaoPartos prenhezes={prenhezes.data} falha={falha} />
          <TauzeStatCard
            label="Prazos da associação"
            value={registros.data ? prazos.length : '---'}
            change={
              !registros.data
                ? veAnimais
                  ? NAO_CARREGOU
                  : SEM_ACESSO
                : c.vencidos > 0
                  ? `${c.vencidos} fora do prazo`
                  : c.primeiro
                    ? `o primeiro em ${diaCurto(c.primeiro, hoje)}`
                    : 'Nada a vencer em 60 dias'
            }
            subtitle="Conta o que já passou do prazo e o que vence em até 60 dias."
            icon={FileText}
            color="#b45309"
            periodLabel="Sem histórico"
          />
        </div>
      )}

      <div className="haras-pilha">
        <div className={veReproducao ? 'haras-duas-colunas' : undefined}>
          {falhouHoje ? (
            <FalhaAoCarregar
              oQue="as tarefas de hoje"
              aoTentar={() => deHoje.filter((q) => q.isError).forEach((q) => void q.refetch())}
            />
          ) : (
            <TabelaResumo
              titulo="Fazer hoje"
              linhas={todas ? tarefas : tarefas.slice(0, TAREFAS_A_VISTA)}
              chave={(t) => t.chave}
              colunas={[
                {
                  titulo: 'Animal',
                  valor: (t) => <Celula principal={<strong>{t.quem}</strong>} apoio={t.apoio} />,
                },
                { titulo: 'O que fazer', valor: (t) => <Selo texto={t.oQue} tom={t.tom} /> },
                { titulo: 'Por quê', valor: (t) => t.porque },
                {
                  titulo: 'Ações',
                  numero: true,
                  valor: (t) => (
                    <Link
                      className="glass-btn secondary haras-acao"
                      to={t.para}
                      aria-label={`Abrir ${t.quem}: ${t.oQue}`}
                    >
                      Abrir
                    </Link>
                  ),
                },
              ]}
              vazio={carregando ? 'Carregando...' : 'Nada para hoje.'}
              rodape={
                tarefas.length > TAREFAS_A_VISTA && (
                  <button
                    type="button"
                    className="glass-btn secondary haras-acao"
                    onClick={() => setTodas(!todas)}
                  >
                    {todas ? 'Mostrar menos' : `Mostrar todas (${tarefas.length})`}
                  </button>
                )
              }
            />
          )}
          {veReproducao &&
            (prenhezes.isError ? (
              <FalhaAoCarregar oQue="os partos" aoTentar={prenhezes.refetch} />
            ) : (
              <TabelaResumo
                titulo="Próximos partos"
                apoio="Ficam em vigília a partir de 15 dias antes."
                linhas={partos}
                chave={(p) => p.id}
                colunas={[
                  {
                    titulo: 'Égua',
                    valor: (p) => (
                      <Celula
                        principal={
                          <strong>
                            {veAnimais ? (
                              <Link to={fichaDoAnimal(true, p.id)}>{p.nome}</Link>
                            ) : (
                              p.nome
                            )}
                          </strong>
                        }
                        apoio={criaDe(p)}
                      />
                    ),
                  },
                  { titulo: 'Previsto', valor: (p) => formatDateBR(p.parto_previsto) },
                  {
                    titulo: 'Faltam',
                    valor: (p) => <Selo {...seloDoParto(p.parto_previsto, hoje)} />,
                  },
                ]}
                vazio={
                  prenhezes.isLoading ? 'Carregando...' : 'Nenhum parto previsto para 60 dias.'
                }
              />
            ))}
        </div>
        {veAnimais &&
          (registros.isError ? (
            <FalhaAoCarregar oQue="os prazos" aoTentar={registros.refetch} />
          ) : (
            <TabelaResumo
              titulo="Prazos da associação"
              apoio="Os mesmos avisos aparecem no sino."
              linhas={prazos}
              chave={(l) => l.chave}
              colunas={[
                {
                  titulo: 'O que enviar',
                  valor: (l) => (
                    <Celula
                      principal={
                        <strong>
                          <Link to="/haras/registros">{l.titulo}</Link>
                        </strong>
                      }
                      apoio={l.associacao ?? undefined}
                    />
                  ),
                },
                { titulo: 'Animais', valor: (l) => <Celula {...quemEnvia(l, hoje)} /> },
                {
                  titulo: 'Prazo',
                  valor: (l) =>
                    l.abre && l.abre > hoje
                      ? `${diaCurto(l.abre, hoje)} a ${formatDateBR(l.prazo!)}`
                      : formatDateBR(l.prazo!),
                },
                { titulo: 'Faltam', valor: (l) => <Selo {...seloDoPrazo(l.prazo, hoje)} /> },
              ]}
              vazio={registros.isLoading ? 'Carregando...' : 'Nenhum prazo vence em 60 dias.'}
            />
          ))}
      </div>
    </div>
  );
};
