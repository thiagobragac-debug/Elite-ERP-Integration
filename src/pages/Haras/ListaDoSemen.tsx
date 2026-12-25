import React, { useMemo } from 'react';
import { Link } from 'react-router-dom';
import { Search, Snowflake } from 'lucide-react';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { BotaoExportar, type FormatoExportacao } from '../../components/DataTable/BotaoExportar';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { fichaDoAnimal } from '../../lib/criacaoDaRota';
import type { SemenDoHaras } from '../../utils/haras';
import { exportarLista } from './exportarLista';
import {
  AbasDaReproducao,
  Celula,
  POUCAS_DOSES,
  Selo,
  type AbaDaReproducao,
} from './PecasDaReproducao';
import type { PainelDaReproducao } from './PaineisDaReproducao';
import { useSemen } from './useReproducaoDoHaras';

const doses = (n: number) => `${n.toLocaleString('pt-BR')} ${n === 1 ? 'dose' : 'doses'}`;
const guardadas = (s: SemenDoHaras) =>
  !s.estocavel
    ? { texto: 'Sem controle', tom: 'neutral' }
    : s.doses <= 0
      ? { texto: 'Acabou', tom: 'danger' }
      : { texto: doses(s.doses), tom: s.doses <= POUCAS_DOSES ? 'warning' : 'active' };

interface Props {
  aoMudarAba: (aba: AbaDaReproducao) => void;
  busca: string;
  aoBuscar: (texto: string) => void;
  podeGuardar: boolean;
  aoAbrirPainel: (painel: PainelDaReproducao) => void;
}

/** Sêmen do Estoque visto pelo garanhão: quantas doses, onde e o que rendeu. */
export const ListaDoSemen: React.FC<Props> = ({
  aoMudarAba,
  busca,
  aoBuscar,
  podeGuardar,
  aoAbrirPainel,
}) => {
  const { data, isLoading, isError, refetch } = useSemen();
  const termo = busca.trim().toLowerCase();
  const lista = useMemo(
    () =>
      (data ?? []).filter((s) =>
        [s.nome, s.garanhao_nome, ...s.depositos.map((d) => d.nome)].some((t) =>
          t?.toLowerCase().includes(termo)
        )
      ),
    [data, termo]
  );

  const exportar = (formato: FormatoExportacao) =>
    exportarLista(
      formato,
      lista.map((s) => ({
        Garanhao: s.garanhao_nome || '',
        Semen: s.nome,
        Doses: s.doses,
        Onde_fica: s.depositos.map((d) => `${d.nome} (${d.doses})`).join(', '),
        Inseminacoes_na_estacao: s.usos,
        Com_resultado: s.com_resultado,
        Prenhez_ou_embriao: s.acertos,
      })),
      'semen_do_haras',
      'Sêmen do haras'
    );

  return (
    <>
      <div className="tauze-controls-row">
        <AbasDaReproducao valor="SEMEN" aoMudar={aoMudarAba} />
        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar garanhão ou depósito..."
            value={busca}
            onChange={(e) => aoBuscar(e.target.value)}
          />
        </div>
        <div className="tauze-filter-group">
          <BotaoExportar aoExportar={exportar} desabilitado={lista.length === 0} />
        </div>
      </div>
      <div className="management-content">
        <ModernTable
          data={lista}
          loading={isLoading}
          emptyState={
            isError ? (
              <FalhaAoCarregar oQue="o sêmen" aoTentar={refetch} />
            ) : termo ? (
              <EmptyState
                title="Nenhum sêmen com essa busca"
                description="Confira o nome do garanhão ou apague a busca para ver todos."
                icon={Search}
              />
            ) : (
              <EmptyState
                title="Nenhum sêmen guardado"
                description="Guarde as doses do seu garanhão ou as compradas: elas baixam sozinhas na inseminação."
                icon={Snowflake}
              />
            )
          }
          columns={[
            {
              header: 'Garanhão',
              align: 'left' as const,
              accessor: (s) => (
                <Celula
                  principal={
                    <strong>
                      {s.garanhao_id ? (
                        <Link to={fichaDoAnimal(true, s.garanhao_id)}>{s.garanhao_nome}</Link>
                      ) : (
                        s.garanhao_nome || 'Não informado'
                      )}
                    </strong>
                  }
                  apoio={s.nome}
                />
              ),
            },
            {
              header: 'Doses',
              align: 'left' as const,
              accessor: (s) => <Selo {...guardadas(s)} />,
            },
            {
              header: 'Onde fica',
              align: 'left' as const,
              accessor: (s) =>
                s.depositos.length === 0 ? (
                  'Nenhum depósito'
                ) : s.depositos.length === 1 ? (
                  s.depositos[0].nome
                ) : (
                  <Celula
                    principal={`${s.depositos.length} depósitos`}
                    apoio={s.depositos.map((d) => `${d.nome}: ${d.doses}`).join(' · ')}
                  />
                ),
            },
            {
              header: 'Na estação',
              align: 'left' as const,
              accessor: (s) =>
                s.usos === 0
                  ? 'Não usado'
                  : `${s.usos} ${s.usos === 1 ? 'inseminação' : 'inseminações'}`,
            },
            {
              header: 'Prenhez ou embrião',
              align: 'left' as const,
              accessor: (s) =>
                s.com_resultado === 0
                  ? 'Sem resultado'
                  : `${s.acertos} de ${s.com_resultado} (${Math.round((100 * s.acertos) / s.com_resultado)}%)`,
            },
          ]}
          actions={
            podeGuardar
              ? (s) => (
                  <button
                    type="button"
                    className="glass-btn secondary haras-acao"
                    onClick={() => aoAbrirPainel({ tipo: 'semen', semen: s })}
                  >
                    {s.garanhao_nome ? 'Guardar doses' : 'Informar garanhão'}
                  </button>
                )
              : undefined
          }
        />
      </div>
    </>
  );
};
