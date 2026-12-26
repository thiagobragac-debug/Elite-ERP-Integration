import React from 'react';
import { Link } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { fichaDoAnimal } from '../../lib/criacaoDaRota';
import { supabase } from '../../lib/supabase';
import { formatDateBR } from '../../utils/date';
import { formatCurrency } from '../../utils/format';
import { abrirArquivo } from './gravarArquivos';

interface Origem {
  codigo: string;
  comprado_em: string | null;
  fornecedor: string | null;
  coletado_em: string | null;
  transferido_em: string;
  receptora_id: string;
  receptora_nome: string;
  nota_nome: string | null;
  nota_caminho: string | null;
  laudo_nome: string | null;
  laudo_caminho: string | null;
  valor: number | null;
}

const Pares: React.FC<{ linhas: [string, React.ReactNode][] }> = ({ linhas }) => (
  <dl className="haras-pares">
    {linhas.map(([rotulo, valor]) => (
      <div key={rotulo}>
        <dt>{rotulo}</dt>
        <dd>{valor}</dd>
      </div>
    ))}
  </dl>
);

/** De qual embrião o potro nasceu e quanto ele custou. Não aparece para quem nasceu da própria mãe. */
export const OrigemDoPotro: React.FC<{ animalId: string }> = ({ animalId }) => {
  const { data, isError, refetch } = useQuery({
    queryKey: ['animal', 'haras-origem', animalId],
    queryFn: async () => {
      const { data: origem, error } = await supabase.rpc('haras_embriao_de_origem', {
        p_animal: animalId,
      });
      if (error) {
        throw error;
      }
      return (origem ?? null) as unknown as Origem | null;
    },
  });
  if (isError) {
    return <FalhaAoCarregar oQue="a origem do potro" aoTentar={refetch} />;
  }
  if (!data) {
    return null;
  }
  const papel = (nome: string, caminho: string | null, arquivo: string | null) =>
    caminho ? (
      <button
        key={nome}
        type="button"
        className="glass-btn secondary haras-acao"
        onClick={() =>
          void abrirArquivo({ caminho, nome: arquivo ?? nome }).catch((e: Error) =>
            toast.error(e.message)
          )
        }
      >
        {nome}
      </button>
    ) : null;
  const papeis = [
    papel('Nota fiscal', data.nota_caminho, data.nota_nome),
    papel('Laudo', data.laudo_caminho, data.laudo_nome),
  ].filter(Boolean);
  const linhas: [string, React.ReactNode][] = [
    ['Embrião', `${data.codigo}, ${data.comprado_em ? 'comprado' : 'da casa'}`],
    ...(data.comprado_em
      ? ([
          [
            'Comprado de',
            `${data.fornecedor ?? 'Não informado'}, em ${formatDateBR(data.comprado_em)}`,
          ],
        ] as [string, React.ReactNode][])
      : []),
    ...(data.coletado_em
      ? ([['Coleta', formatDateBR(data.coletado_em)]] as [string, React.ReactNode][])
      : []),
    ['Transferência', formatDateBR(data.transferido_em)],
    [
      'Gestada por',
      <Link key="receptora" to={fichaDoAnimal(true, data.receptora_id)}>
        {data.receptora_nome}
      </Link>,
    ],
    ...(data.comprado_em
      ? ([
          [
            'Documentos',
            papeis.length > 0 ? <span className="haras-papeis">{papeis}</span> : 'Falta anexar',
          ],
        ] as [string, React.ReactNode][])
      : []),
  ];
  return (
    <div className="haras-duas-colunas">
      <section className="info-panel" aria-label="Origem">
        <div className="haras-quadro-topo">
          <h2>Origem</h2>
        </div>
        <Pares linhas={linhas} />
      </section>
      {data.valor !== null && (
        <section className="info-panel" aria-label="Custo até o nascimento">
          <div className="haras-quadro-topo">
            <h2>Custo até o nascimento</h2>
          </div>
          <Pares
            linhas={[
              ['Embrião', formatCurrency(data.valor)],
              ['Total', formatCurrency(data.valor)],
            ]}
          />
          <p className="haras-vazio">
            O valor do embrião entra no custo do potro no dia em que ele nasce.
          </p>
        </section>
      )}
    </div>
  );
};
