import React, { useState } from 'react';
import { Link } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { GitBranch } from 'lucide-react';
import { SidePanel } from '../../components/Layout/SidePanel';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { supabase } from '../../lib/supabase';
import { fichaDoAnimal } from '../../lib/criacaoDaRota';
import { STATUS_REBANHO_VIVO, statusDoAnimal } from '../../utils/animalUtils';
import {
  NOME_DO_PARENTE,
  useGenealogia,
  type Genealogia,
  type Parente,
  type Posicao,
} from './useFichaDoCavalo';

const LADOS = ['P', 'M'] as const;
const avosDe = (lado: 'P' | 'M') => [`${lado}P`, `${lado}M`] as Posicao[];
const TODOS: Posicao[] = ['P', 'M', 'PP', 'PM', 'MP', 'MM'];

const ondeEsta = (p?: Parente) => {
  if (!p?.nome) {
    return '';
  }
  if (!p.animal_id) {
    return ', de fora';
  }
  return (STATUS_REBANHO_VIVO as readonly string[]).includes(statusDoAnimal(p.status))
    ? ', no plantel'
    : ', já saiu do plantel';
};

const No: React.FC<{ posicao: Posicao; parente?: Parente }> = ({ posicao, parente }) => {
  const parentesco =
    posicao.length === 1 ? NOME_DO_PARENTE[posicao] : posicao[1] === 'P' ? 'Avô' : 'Avó';
  return (
    <div className={`arvore-no ${parente?.nome ? '' : 'vazio'}`}>
      <strong>
        {parente?.animal_id ? (
          <Link to={fichaDoAnimal(true, parente.animal_id)}>{parente.nome}</Link>
        ) : (
          parente?.nome ||
          (parentesco === 'Mãe' || parentesco === 'Avó' ? 'Não informada' : 'Não informado')
        )}
      </strong>
      <span>
        {parentesco}
        {ondeEsta(parente)}
        {parente?.registro ? ` · ${parente.registro}` : ''}
      </span>
    </div>
  );
};

const PainelDaGenealogia: React.FC<{
  animalId: string;
  genealogia: Genealogia;
  aoFechar: () => void;
}> = ({ animalId, genealogia, aoFechar }) => {
  const queryClient = useQueryClient();
  const [salvando, setSalvando] = useState(false);
  const [campos, setCampos] = useState(() =>
    Object.fromEntries(
      TODOS.map((p) => [
        p,
        { nome: genealogia[p]?.nome ?? '', registro: genealogia[p]?.registro ?? '' },
      ])
    )
  );
  // parente cadastrado, ou avô de pai cadastrado, é informado na ficha dele
  const daqui = (p: Posicao) => !genealogia[p[0] as Posicao]?.animal_id;
  const mudou = (p: Posicao) =>
    campos[p].nome.trim() !== (genealogia[p]?.nome ?? '') ||
    campos[p].registro.trim() !== (genealogia[p]?.registro ?? '');

  const salvar = async () => {
    const itens = TODOS.filter((p) => daqui(p) && mudou(p)).map((p) => ({
      posicao: p,
      nome: campos[p].nome.trim(),
      registro: campos[p].registro.trim(),
    }));
    if (itens.length === 0) {
      aoFechar();
      return;
    }
    setSalvando(true);
    const { error } = await supabase.rpc('haras_genealogia_salvar', {
      p_animal: animalId,
      p_itens: itens,
    });
    setSalvando(false);
    if (error) {
      toast.error(error.message);
      return;
    }
    queryClient.invalidateQueries({ queryKey: ['animal'] });
    toast.success('Genealogia gravada.');
    aoFechar();
  };

  const campo = (p: Posicao, qual: 'nome' | 'registro', maximo: number) => (
    <div className="tauze-field-group">
      <label className="tauze-label" htmlFor={`parente-${p}-${qual}`}>
        {qual === 'nome' ? NOME_DO_PARENTE[p] : 'Registro (opcional)'}
      </label>
      <input
        id={`parente-${p}-${qual}`}
        className="tauze-input"
        type="text"
        maxLength={maximo}
        value={campos[p][qual]}
        onChange={(e) => setCampos((c) => ({ ...c, [p]: { ...c[p], [qual]: e.target.value } }))}
      />
    </div>
  );

  return (
    <SidePanel
      isOpen
      size="medium"
      onClose={aoFechar}
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
      title="Pais e avós de fora"
      subtitle="Quem não está no cadastro entra só com nome e registro."
      icon={GitBranch}
      submitLabel="Salvar"
      loading={salvando}
    >
      {LADOS.map((lado) => {
        const parente = genealogia[lado];
        return (
          <section key={lado} className="tauze-form-section">
            {parente?.animal_id ? (
              <p className="haras-vazio">
                {NOME_DO_PARENTE[lado]}: <strong>{parente.nome}</strong>, do cadastro. Os avós deste
                lado são informados na{' '}
                <Link to={fichaDoAnimal(true, parente.animal_id)}>ficha de {parente.nome}</Link>.
              </p>
            ) : (
              ([lado, ...avosDe(lado)] as Posicao[]).map((p) => (
                <div key={p} className="tauze-input-grid grid-col-2">
                  {campo(p, 'nome', 120)}
                  {campo(p, 'registro', 60)}
                </div>
              ))
            )}
          </section>
        );
      })}
      <p className="haras-vazio">
        Se o pai ou a mãe estiver no cadastro, escolha em Editar: a família vem junto.
      </p>
    </SidePanel>
  );
};

export const ArvoreGenealogica: React.FC<{
  animalId: string;
  nome: string;
  apoio: string;
  podeEditar: boolean;
}> = ({ animalId, nome, apoio, podeEditar }) => {
  const [editando, setEditando] = useState(false);
  const { data, isLoading, isError, refetch } = useGenealogia(animalId);
  if (isError) {
    return <FalhaAoCarregar oQue="a genealogia" aoTentar={refetch} />;
  }
  const g = data ?? {};
  const temDeFora = LADOS.some((l) => !g[l]?.animal_id);
  return (
    <section className="info-panel" aria-label="Genealogia" aria-busy={isLoading}>
      <div className="haras-quadro-topo">
        <div>
          <h2>Genealogia</h2>
          <p>
            Pais e avós vêm dos animais cadastrados. Quem é de fora entra só com nome e registro.
          </p>
        </div>
        {podeEditar && temDeFora && !isLoading && (
          <button type="button" className="glass-btn secondary" onClick={() => setEditando(true)}>
            Informar pais e avós
          </button>
        )}
      </div>
      <div className="arvore">
        <div className="arvore-no proprio">
          <strong>{nome}</strong>
          <span>{apoio}</span>
        </div>
        <div className="arvore-ramos">
          {LADOS.map((lado) => (
            <div key={lado} className="arvore-ramo">
              <No posicao={lado} parente={g[lado]} />
              <div className="arvore-ramos">
                {avosDe(lado).map((p) => (
                  <No key={p} posicao={p} parente={g[p]} />
                ))}
              </div>
            </div>
          ))}
        </div>
      </div>
      {editando && (
        <PainelDaGenealogia
          animalId={animalId}
          genealogia={g}
          aoFechar={() => setEditando(false)}
        />
      )}
    </section>
  );
};
