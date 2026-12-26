import React, { useEffect, useMemo, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Baby, HeartPulse, Search } from 'lucide-react';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { BotaoExportar, type FormatoExportacao } from '../../components/DataTable/BotaoExportar';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { fichaDoAnimal } from '../../lib/criacaoDaRota';
import { formatDateBR, getTodayStr } from '../../utils/date';
import {
  diaCurto,
  diasEntre,
  nomeDoPapel,
  passoDaEgua,
  passoDaPrenhez,
  textoDoControle,
  type EguaAcompanhada,
  type EguaPrenhe,
} from '../../utils/haras';
import { exportarLista } from './exportarLista';
import { AbasDaReproducao, Celula, Selo, type AbaDaReproducao } from './PecasDaReproducao';
import type { PainelDaReproducao } from './PaineisDaReproducao';
import { useAcompanhamento, usePrenhezes } from './useReproducaoDoHaras';

const NomeDaEgua: React.FC<{ egua: Pick<EguaAcompanhada, 'id' | 'nome' | 'papel'> }> = ({
  egua,
}) => (
  <Celula
    principal={
      <strong>
        <Link to={fichaDoAnimal(true, egua.id)}>{egua.nome}</Link>
      </strong>
    }
    apoio={nomeDoPapel(egua.papel, 'F')}
  />
);
const ultimoControle = (e: EguaAcompanhada, hoje: string) => {
  if (!e.controle_data) {
    return { principal: 'Sem controle', apoio: undefined };
  }
  const { principal, resto } = textoDoControle(e);
  return { principal, apoio: [diaCurto(e.controle_data, hoje), ...resto].join(' · ') };
};
const garanhaoOuUso = (e: EguaAcompanhada, hoje: string) => {
  if (e.papel === 'receptora' && !e.cobertura_data) {
    return { principal: 'Receber embrião', apoio: undefined };
  }
  if (e.cobertura_metodo === 'TE' && e.cobertura_data) {
    return {
      principal: 'Recebeu embrião',
      apoio: [`em ${diaCurto(e.cobertura_data, hoje)}`, e.garanhao_nome]
        .filter(Boolean)
        .join(' · '),
    };
  }
  const apoio = [
    e.cobertura_data && `coberta em ${diaCurto(e.cobertura_data, hoje)}`,
    e.cria_muar && 'cria será muar',
  ].filter(Boolean);
  return { principal: e.garanhao_nome || 'Não escolhido', apoio: apoio.join(' · ') || undefined };
};
const NOME_DA_ACAO = {
  inseminar: 'Inseminar',
  controlar: 'Controlar',
  coletar: 'Coletar',
  ultrassom: 'Diagnosticar',
};

interface Props {
  aba: 'ACOMPANHAMENTO' | 'PRENHEZES';
  aoMudarAba: (aba: AbaDaReproducao) => void;
  busca: string;
  aoBuscar: (texto: string) => void;
  podeLancar: boolean;
  aoAbrirPainel: (painel: PainelDaReproducao) => void;
  aoInseminar: (egua: EguaAcompanhada) => void;
  aoRegistrarParto: (egua: EguaPrenhe) => void;
}

/** Acompanhamento e Prenhezes: cada égua com o próximo passo e o botão que o cumpre. */
export const ListasDaReproducao: React.FC<Props> = ({
  aba,
  aoMudarAba,
  busca,
  aoBuscar,
  podeLancar,
  aoAbrirPainel,
  aoInseminar,
  aoRegistrarParto,
}) => {
  const hoje = getTodayStr();
  const noAcompanhamento = aba === 'ACOMPANHAMENTO';
  const acompanhamento = useAcompanhamento();
  const prenhezes = usePrenhezes();
  const consulta = noAcompanhamento ? acompanhamento : prenhezes;
  const [comParadas, setComParadas] = useState(false);

  const paradas = acompanhamento.data?.eguas.filter((e) => !e.ativa).length ?? 0;
  const termo = busca.trim().toLowerCase();
  const eguas = useMemo(() => {
    const contem = (...textos: (string | null)[]) =>
      textos.some((t) => t?.toLowerCase().includes(termo));
    return (acompanhamento.data?.eguas ?? []).filter(
      (e) => (comParadas || e.ativa) && contem(e.nome, e.brinco, e.chip, e.garanhao_nome)
    );
  }, [acompanhamento.data, comParadas, termo]);
  const prenhes = useMemo(
    () =>
      (prenhezes.data ?? []).filter((p) =>
        [p.nome, p.brinco, p.garanhao_nome, p.doadora_nome, p.embriao].some((t) =>
          t?.toLowerCase().includes(termo)
        )
      ),
    [prenhezes.data, termo]
  );

  const exportar = (formato: FormatoExportacao) => {
    const linhas = noAcompanhamento
      ? eguas.map((e) => {
          const controle = ultimoControle(e, hoje);
          return {
            Egua: e.nome,
            Identificacao: e.brinco,
            Papel: nomeDoPapel(e.papel, 'F'),
            Data_do_controle: e.controle_data ? formatDateBR(e.controle_data) : '',
            Ultimo_controle: e.controle_data
              ? [controle.principal, ...textoDoControle(e).resto].join(', ')
              : '',
            Ovulacao: e.ovulacao ? formatDateBR(e.ovulacao) : '',
            Cobertura: e.cobertura_data ? formatDateBR(e.cobertura_data) : '',
            Garanhao: e.garanhao_nome || '',
            Proximo_passo: passoDaEgua(e, hoje)?.texto ?? '',
          };
        })
      : prenhes.map((p) => ({
          Egua: p.nome,
          Identificacao: p.brinco,
          Papel: nomeDoPapel(p.papel, 'F'),
          Garanhao: p.garanhao_nome || '',
          Embriao: p.embriao || '',
          Doadora: p.doadora_nome || '',
          Dias_de_prenhez: p.dia_zero ? diasEntre(p.dia_zero, hoje) : '',
          Ultimo_exame: p.ultimo_exame ? formatDateBR(p.ultimo_exame) : '',
          Parto_previsto: p.parto_previsto ? formatDateBR(p.parto_previsto) : '',
          Proximo_passo: passoDaPrenhez(p, hoje).texto,
        }));
    const titulo = noAcompanhamento ? 'Acompanhamento das éguas' : 'Éguas prenhes';
    const arquivo = noAcompanhamento ? 'acompanhamento_eguas' : 'eguas_prenhes';
    exportarLista(formato, linhas, arquivo, titulo);
  };

  const cumprir = (e: EguaAcompanhada) => {
    const acao = passoDaEgua(e, hoje)?.acao ?? 'controlar';
    if (acao === 'inseminar') {
      aoInseminar(e);
    } else {
      aoAbrirPainel({
        tipo: acao === 'ultrassom' ? 'ultrassom' : acao === 'coletar' ? 'coleta' : 'controle',
        eguaId: e.id,
      });
    }
  };

  // Painel do haras > Abrir: chega com ?egua= e já abre o lançamento dela
  const [parametros, setParametros] = useSearchParams();
  const eguaPedida = parametros.get('egua');
  const pronta = !consulta.isLoading;
  useEffect(() => {
    if (!eguaPedida || !pronta) {
      return;
    }
    setParametros(
      (antes) => {
        const n = new URLSearchParams(antes);
        n.delete('egua');
        return n;
      },
      { replace: true }
    );
    const egua = acompanhamento.data?.eguas.find((e) => e.id === eguaPedida);
    const prenhe = prenhezes.data?.find((p) => p.id === eguaPedida);
    const achada = noAcompanhamento ? egua : prenhe;
    if (!achada) {
      return;
    }
    if (!podeLancar) {
      queueMicrotask(() => aoBuscar(achada.nome));
    } else if (noAcompanhamento) {
      queueMicrotask(() => cumprir(achada as EguaAcompanhada));
    } else {
      queueMicrotask(() => aoAbrirPainel({ tipo: 'ultrassom', eguaId: eguaPedida }));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [eguaPedida, pronta]);

  const vazio = consulta.isError ? (
    <FalhaAoCarregar
      oQue={noAcompanhamento ? 'o acompanhamento' : 'as prenhezes'}
      aoTentar={consulta.refetch}
    />
  ) : termo ? (
    <EmptyState
      title="Nenhuma égua com essa busca"
      description="Confira o nome ou apague a busca para ver todas."
      icon={Search}
    />
  ) : noAcompanhamento ? (
    <EmptyState
      title="Nenhuma égua em acompanhamento"
      description="Lance o primeiro controle ou uma cobertura: a égua entra aqui com o dia do próximo passo."
      icon={HeartPulse}
    />
  ) : (
    <EmptyState
      title="Nenhuma égua prenhe"
      description="A égua entra aqui quando o ultrassom confirma a prenhez."
      icon={Baby}
    />
  );

  return (
    <>
      <div className="tauze-controls-row">
        <AbasDaReproducao valor={aba} aoMudar={aoMudarAba} />
        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar pela égua ou pelo garanhão..."
            value={busca}
            onChange={(e) => aoBuscar(e.target.value)}
          />
        </div>
        {noAcompanhamento && paradas > 0 && (
          <label className="barra-marcar" title="Sem controle nem cobertura nos últimos 45 dias">
            <input
              type="checkbox"
              checked={comParadas}
              onChange={(e) => setComParadas(e.target.checked)}
            />
            Paradas ({paradas})
          </label>
        )}
        <div className="tauze-filter-group">
          <BotaoExportar
            aoExportar={exportar}
            desabilitado={(noAcompanhamento ? eguas : prenhes).length === 0}
          />
        </div>
      </div>
      <div className="management-content">
        {noAcompanhamento ? (
          <ModernTable
            key="acompanhamento"
            data={eguas}
            loading={acompanhamento.isLoading}
            emptyState={vazio}
            columns={[
              { header: 'Égua', align: 'left' as const, accessor: (e) => <NomeDaEgua egua={e} /> },
              {
                header: 'Último controle',
                align: 'left' as const,
                accessor: (e) => <Celula {...ultimoControle(e, hoje)} />,
              },
              {
                header: 'Ovulação',
                align: 'left' as const,
                accessor: (e) =>
                  e.ovulacao ? (
                    <Celula
                      principal={diaCurto(e.ovulacao, hoje)}
                      apoio={`hoje é o dia ${diasEntre(e.ovulacao, hoje)}`}
                    />
                  ) : e.controle_data ? (
                    'Não ovulou'
                  ) : (
                    'Não informada'
                  ),
              },
              {
                header: 'Garanhão ou uso',
                align: 'left' as const,
                accessor: (e) => <Celula {...garanhaoOuUso(e, hoje)} />,
              },
              {
                header: 'Próximo passo',
                align: 'left' as const,
                accessor: (e) => {
                  const p = passoDaEgua(e, hoje);
                  return p && e.ativa ? <Selo {...p} /> : <Selo texto="Parada" tom="neutral" />;
                },
              },
            ]}
            actions={
              podeLancar
                ? (e) => (
                    <button
                      type="button"
                      className="glass-btn secondary haras-acao"
                      onClick={() => cumprir(e)}
                    >
                      {e.ativa
                        ? NOME_DA_ACAO[passoDaEgua(e, hoje)?.acao ?? 'controlar']
                        : 'Controlar'}
                    </button>
                  )
                : undefined
            }
          />
        ) : (
          <ModernTable
            key="prenhezes"
            data={prenhes}
            loading={prenhezes.isLoading}
            emptyState={vazio}
            columns={[
              { header: 'Égua', align: 'left' as const, accessor: (p) => <NomeDaEgua egua={p} /> },
              {
                header: 'Garanhão',
                align: 'left' as const,
                accessor: (p) => (
                  <Celula
                    principal={p.garanhao_nome || 'Não informado'}
                    apoio={
                      [
                        p.doadora_nome && `embrião de ${p.doadora_nome}`,
                        p.cria_muar && 'cria será muar',
                      ]
                        .filter(Boolean)
                        .join(' · ') || undefined
                    }
                  />
                ),
              },
              {
                header: 'Prenhez',
                align: 'left' as const,
                accessor: (p) => (
                  <Celula
                    principal={
                      p.dia_zero ? `${diasEntre(p.dia_zero, hoje)} dias` : 'Sem data de início'
                    }
                    apoio={
                      [
                        p.ultimo_exame && `exame em ${diaCurto(p.ultimo_exame, hoje)}`,
                        p.gemeos && 'gêmeos',
                      ]
                        .filter(Boolean)
                        .join(' · ') || undefined
                    }
                  />
                ),
              },
              {
                header: 'Parto previsto',
                align: 'left' as const,
                accessor: (p) => (p.parto_previsto ? formatDateBR(p.parto_previsto) : 'Sem data'),
              },
              {
                header: 'Próximo passo',
                align: 'left' as const,
                accessor: (p) => <Selo {...passoDaPrenhez(p, hoje)} />,
              },
            ]}
            actions={
              podeLancar
                ? (p) => (
                    <button
                      type="button"
                      className="glass-btn secondary haras-acao"
                      onClick={() =>
                        p.passo === 'parto'
                          ? aoRegistrarParto(p)
                          : aoAbrirPainel({ tipo: 'ultrassom', eguaId: p.id })
                      }
                    >
                      {p.passo === 'parto' ? 'Registrar parto' : 'Diagnosticar'}
                    </button>
                  )
                : undefined
            }
          />
        )}
      </div>
    </>
  );
};
