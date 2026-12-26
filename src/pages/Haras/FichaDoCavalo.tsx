import React, { useState } from 'react';
import { Link } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { Baby, HeartPulse, Search } from 'lucide-react';
import { BotaoExportar, type FormatoExportacao } from '../../components/DataTable/BotaoExportar';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { TabelaResumo } from '../../components/DataTable/TabelaResumo';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { useTenantFarm } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { fichaDoAnimal } from '../../lib/criacaoDaRota';
import { supabase } from '../../lib/supabase';
import { calculateIdadeMeses, statusDoAnimal, statusRotulo } from '../../utils/animalUtils';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { formatCurrency } from '../../utils/format';
import { idadeNoDia } from '../../utils/harasRegistros';
import { nomeDoPapel, papelDoCavalo } from '../../utils/haras';
import { FichaReprodutiva } from '../Bovinocultura/components/FichaReprodutiva';
import { ArquivosDoCavalo, BotaoDeFotos } from './ArquivosDoCavalo';
import { ArvoreGenealogica } from './ArvoreGenealogica';
import { ControlesDaEgua } from './ControlesDaEgua';
import { OrigemDoPotro } from './OrigemDoPotro';
import { TOM_DO_PAPEL } from './colunasDoPlantel';
import { useArquivosDoCavalo, useCrias, type Cria } from './useFichaDoCavalo';

type Aba = 'genealogia' | 'reproducao' | 'crias' | 'saude' | 'documentos' | 'custos' | 'historico';

const ABAS: { id: Aba; nome: string }[] = [
  { id: 'genealogia', nome: 'Genealogia' },
  { id: 'reproducao', nome: 'Reprodução' },
  { id: 'crias', nome: 'Crias' },
  { id: 'saude', nome: 'Saúde e casco' },
  { id: 'documentos', nome: 'Documentos' },
  { id: 'custos', nome: 'Custos' },
  { id: 'historico', nome: 'Histórico' },
];
const COM_BUSCA: Aba[] = ['crias', 'saude', 'documentos'];

interface Evento {
  date: string;
  category: string;
  desc: string;
}

interface Props {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  animal: any;
  nome: string;
  eventos: Evento[];
  /** null: quem abriu a ficha não vê valores, ou a conta não carregou. */
  custoAcumulado: number | null;
  /** Os quadros de custo, peso e linha do tempo são os mesmos da ficha do Rebanho. */
  custos: React.ReactNode;
  historico: React.ReactNode;
}

const hojeDaCria = (c: Cria) => {
  if (statusDoAnimal(c.status) !== 'ATIVO') {
    return { texto: statusRotulo(c.status), tom: 'neutral' };
  }
  const papel = papelDoCavalo(c, calculateIdadeMeses(c.data_nascimento));
  return { texto: nomeDoPapel(papel, c.sexo), tom: TOM_DO_PAPEL[papel] };
};
const nomeDaCria = (c: Cria) => c.nome || c.brinco;

export const FichaDoCavalo: React.FC<Props> = ({
  animal,
  nome,
  eventos,
  custoAcumulado,
  custos,
  historico,
}) => {
  const { can } = usePermissions();
  const { activeTenantId } = useTenantFarm();
  const podeEditar = can('haras', 'write') && can('bovinocultura_animais', 'write');
  const [aba, setAba] = useState<Aba>('genealogia');
  const [busca, setBusca] = useState('');
  const femea = animal.sexo === 'F';
  const arquivos = useArquivosDoCavalo(animal.id);
  const crias = useCrias(animal.id);
  // a mesma consulta da ficha reprodutiva: uma leitura só
  const { data: reproducao } = useQuery({
    queryKey: ['animal_ficha_reprodutiva', activeTenantId, animal.id],
    enabled: !!activeTenantId && femea,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('animal_ficha_reprodutiva', {
        p_animal_id: animal.id,
      });
      return error ? null : data;
    },
  });

  const foto = arquivos.data?.find((a) => a.principal);
  const temDna = arquivos.data?.some((a) => a.tipo === 'dna');
  const nascimento = animal.data_nascimento
    ? formatDateBR(animal.data_nascimento)
    : 'Nascimento não informado';
  const outroLado = femea ? ('P' as const) : ('M' as const);
  const nomeDoOutro = femea ? 'Pai' : 'Mãe';
  const contem = (texto: string) => texto.toLowerCase().includes(busca.trim().toLowerCase());
  const listaDeCrias = (crias.data ?? []).filter((c) =>
    contem(`${nomeDaCria(c)} ${c.brinco} ${c.pais?.[outroLado]?.nome ?? ''}`)
  );
  const saude = eventos
    .map((e, i) => ({ ...e, id: String(i) }))
    .filter((e) => ['sanidade', 'castracao'].includes(e.category) && contem(e.desc));

  const dados: [string, React.ReactNode][] = [
    ['Registro', animal.registro_associacao || 'Sem registro'],
    ['Chip', animal.brinco_eletronico || 'Não informado'],
    ['DNA', arquivos.isLoading ? '...' : temDna ? 'Arquivado' : 'Não arquivado'],
    ['Dono', animal.haras_dono || 'A própria fazenda'],
    [
      'Crias registradas',
      crias.isError ? 'Não carregou' : crias.isLoading ? '...' : String(crias.data?.length ?? 0),
    ],
    femea
      ? [
          'Último parto',
          reproducao?.ultimo_parto ? formatDateBR(reproducao.ultimo_parto) : 'Nenhum',
        ]
      : ['Peão responsável', animal.responsavel || 'Não informado'],
    ['Lote', animal.lotes?.nome || 'Sem lote'],
    ...(custoAcumulado === null
      ? []
      : [['Custo acumulado', formatCurrency(custoAcumulado)] as [string, string]]),
  ];

  const colunasDaCria = [
    {
      titulo: 'Cria',
      valor: (c: Cria) => (
        <div className="haras-celula">
          <strong>
            <Link to={fichaDoAnimal(true, c.id)}>{nomeDaCria(c)}</Link>
          </strong>
          <span className="sub-meta">
            {c.data_nascimento ? idadeNoDia(c.data_nascimento, getTodayStr()) : 'Sem idade'}
          </span>
        </div>
      ),
    },
    {
      titulo: nomeDoOutro,
      valor: (c: Cria) => c.pais?.[outroLado]?.nome || (femea ? 'Não informado' : 'Não informada'),
    },
    {
      titulo: 'Hoje',
      valor: (c: Cria) => {
        const h = hojeDaCria(c);
        return <span className={`status-pill selo-do-haras ${h.tom}`}>{h.texto}</span>;
      },
    },
  ];

  const exportar = (formato: FormatoExportacao) => {
    const linhas =
      aba === 'saude'
        ? saude.map((e) => ({ Data: formatDateBR(e.date), Manejo: e.desc }))
        : listaDeCrias.map((c) => ({
            Cria: nomeDaCria(c),
            Identificacao: c.brinco,
            Sexo: c.sexo === 'M' ? 'Macho' : 'Fêmea',
            Nascimento: c.data_nascimento || 'N/I',
            [femea ? 'Pai' : 'Mae']: c.pais?.[outroLado]?.nome || '',
            Hoje: hojeDaCria(c).texto,
          }));
    const titulo = `${aba === 'saude' ? 'Saúde e casco' : 'Crias'} de ${nome}`;
    const arquivo = `${aba}_${nome.replace(/[^\w-]+/g, '_')}`;
    if (formato === 'csv') {
      exportToCSV(linhas, arquivo);
    } else if (formato === 'excel') {
      exportToExcel(linhas, arquivo);
    } else {
      exportToPDF(linhas, arquivo, titulo);
    }
  };

  return (
    <div className="haras-ficha">
      <div className="haras-ficha-topo">
        <div className="haras-foto">
          {foto?.url ? (
            <img src={foto.url} alt={`Foto de ${nome}`} />
          ) : podeEditar && !arquivos.isLoading && !arquivos.isError ? (
            <BotaoDeFotos animalId={animal.id} rotulo="Adicionar foto" />
          ) : (
            <span>{arquivos.isLoading ? 'Carregando foto...' : 'Sem foto'}</span>
          )}
        </div>
        <dl className="haras-dados">
          {dados.map(([rotulo, valor]) => (
            <div key={rotulo}>
              <dt>{rotulo}</dt>
              <dd>{valor}</dd>
            </div>
          ))}
        </dl>
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group" role="group" aria-label="Partes da ficha">
          {ABAS.map(({ id, nome: rotulo }) => (
            <button
              key={id}
              type="button"
              className={`tauze-tab-item ${aba === id ? 'active' : ''}`}
              aria-pressed={aba === id}
              onClick={() => {
                setAba(id);
                setBusca('');
              }}
            >
              {rotulo}
            </button>
          ))}
        </div>
        {COM_BUSCA.includes(aba) && (
          <div className="tauze-search-wrapper">
            <Search size={18} className="s-icon" />
            <input
              type="text"
              className="tauze-search-input"
              placeholder="Buscar na ficha..."
              value={busca}
              onChange={(e) => setBusca(e.target.value)}
            />
          </div>
        )}
        {(aba === 'crias' || aba === 'saude') && (
          <div className="tauze-filter-group">
            <BotaoExportar
              aoExportar={exportar}
              desabilitado={(aba === 'saude' ? saude : listaDeCrias).length === 0}
            />
          </div>
        )}
      </div>

      {aba === 'genealogia' && (
        <div className="haras-pilha">
          <div className="haras-duas-colunas">
            <ArvoreGenealogica
              animalId={animal.id}
              nome={nome}
              apoio={nascimento}
              podeEditar={podeEditar}
            />
            {crias.isError ? (
              <FalhaAoCarregar oQue="as crias" aoTentar={crias.refetch} />
            ) : (
              <TabelaResumo
                titulo="Últimas crias"
                linhas={(crias.data ?? []).slice(0, 5)}
                chave={(c) => c.id}
                colunas={colunasDaCria}
                vazio={crias.isLoading ? 'Carregando...' : 'Nenhuma cria registrada.'}
              />
            )}
          </div>
          {animal.parto_evento_id && <OrigemDoPotro animalId={animal.id} />}
        </div>
      )}
      {aba === 'reproducao' && (
        <div className="haras-pilha">
          <FichaReprodutiva
            animalId={animal.id}
            vazio={
              <EmptyState
                title="Nada na reprodução"
                description="Coberturas, prenhezes e partos aparecem aqui depois de lançados."
                icon={HeartPulse}
              />
            }
          />
          {femea && <ControlesDaEgua animalId={animal.id} />}
        </div>
      )}
      {aba === 'crias' &&
        (crias.isError ? (
          <FalhaAoCarregar oQue="as crias" aoTentar={crias.refetch} />
        ) : (
          <ModernTable
            data={listaDeCrias}
            loading={crias.isLoading}
            columns={[
              { header: 'Cria', align: 'left' as const, accessor: colunasDaCria[0].valor },
              { header: nomeDoOutro, align: 'left' as const, accessor: colunasDaCria[1].valor },
              {
                header: 'Sexo',
                align: 'left' as const,
                accessor: (c: Cria) => (c.sexo === 'M' ? 'Macho' : 'Fêmea'),
              },
              {
                header: 'Nascimento',
                align: 'left' as const,
                accessor: (c: Cria) =>
                  c.data_nascimento ? formatDateBR(c.data_nascimento) : 'Não informado',
              },
              { header: 'Hoje', align: 'left' as const, accessor: colunasDaCria[2].valor },
            ]}
            emptyState={
              <EmptyState
                title={busca.trim() ? 'Nenhuma cria com essa busca' : 'Nenhuma cria registrada'}
                description="Entram aqui os animais que têm este cavalo como pai ou mãe no cadastro."
                icon={Baby}
              />
            }
          />
        ))}
      {aba === 'saude' && (
        <ModernTable
          data={saude}
          columns={[
            { header: 'Data', align: 'left' as const, accessor: (e) => formatDateBR(e.date) },
            { header: 'Manejo', align: 'left' as const, accessor: (e) => e.desc },
          ]}
          emptyState={
            <EmptyState
              title={busca.trim() ? 'Nenhum manejo com essa busca' : 'Nenhum manejo de saúde'}
              description="Vacinas, exames, casco e dentes aparecem aqui depois de lançados."
              icon={HeartPulse}
            />
          }
        />
      )}
      {aba === 'documentos' && (
        <ArquivosDoCavalo animalId={animal.id} podeEditar={podeEditar} busca={busca} />
      )}
      {aba === 'custos' &&
        (custos || (
          <p className="haras-vazio">Os custos aparecem para quem tem acesso ao Financeiro.</p>
        ))}
      {aba === 'historico' && <div className="haras-duas-colunas">{historico}</div>}
    </div>
  );
};
