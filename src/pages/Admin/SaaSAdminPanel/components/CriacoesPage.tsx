import React, { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { motion } from 'framer-motion';
import { Trash2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { FalhaAoCarregar } from '../../../../components/Feedback/FalhaAoCarregar';
import { SearchableSelect } from '../../../../components/Forms/SearchableSelect';
import { FormSection } from '../../../../components/Forms/UI/FormSection';
import { ESPECIE_DO_CADASTRO } from '../../../../constants/especies';
import { useConfirm } from '../../../../contexts/ConfirmContext';
import { supabase } from '../../../../lib/supabase';
import { logAudit } from '../../../../utils/audit';
import { nomeDaCriacao } from '../../../../utils/limitesPorCriacao';

const SITUACOES = [
  { id: 'guardada', nome: 'Guardada', quem: 'Ninguém escolhe' },
  { id: 'em_teste', nome: 'Em teste', quem: 'Só as contas de teste abaixo' },
  { id: 'lancada', nome: 'Lançada', quem: 'Todos os clientes' },
] as const;
type SituacaoDaEspecie = (typeof SITUACOES)[number]['id'];

interface Especie {
  id: string;
  nome: string;
  criacao_limite: string;
  situacao: SituacaoDaEspecie;
}

const CHAVE = ['saas_criacoes'];

async function lerCriacoes() {
  const [especies, contas] = await Promise.all([
    supabase.from('especies').select('id, nome, criacao_limite, situacao').order('nome'),
    supabase.from('especies_contas_de_teste').select('tenant_id'),
  ]);
  if (especies.error || contas.error) {
    throw especies.error ?? contas.error;
  }
  return {
    especies: (especies.data ?? []) as Especie[],
    contas: ((contas.data ?? []) as { tenant_id: string }[]).map((c) => c.tenant_id),
  };
}

/** A regra de acesso do banco não dá erro: só não muda nenhuma linha. */
const conferirGravacao = (r: { data: unknown[] | null; error: unknown }) => {
  if (r.error) {
    throw r.error;
  }
  if (!r.data?.length) {
    throw new Error('sem permissão de administrador do sistema');
  }
};

/** Administrador: quem já pode escolher cada criação em "O que você cria?". */
export const CriacoesPage: React.FC<{
  tenantsList: { id: string; name: string }[];
}> = ({ tenantsList }) => {
  const { confirm } = useConfirm();
  const qc = useQueryClient();
  const [novaConta, setNovaConta] = useState('');
  const { data, isLoading, isError, refetch } = useQuery({
    queryKey: CHAVE,
    queryFn: lerCriacoes,
  });

  const gravar = useMutation({
    mutationFn: async ({ fazer }: { fazer: () => Promise<void>; feito: string; o: string }) =>
      fazer(),
    onSuccess: (_r, { feito, o }) => {
      toast.success(feito);
      logAudit({
        tenant_id: '00000000-0000-0000-0000-000000000000',
        action: 'Update Species',
        entity: 'Species',
        description: feito,
        new_data: { details: o },
      });
    },
    onError: (e: Error) => toast.error(`Não foi possível salvar: ${e.message}`),
    onSettled: () => qc.invalidateQueries({ queryKey: CHAVE }),
  });

  if (isError) {
    return <FalhaAoCarregar oQue="as criações" aoTentar={() => refetch()} />;
  }
  if (isLoading || !data) {
    return <p className="aviso-da-tela">Carregando as criações...</p>;
  }

  const nomeDaConta = (id: string) => tenantsList.find((t) => t.id === id)?.name ?? id;

  const mudarSituacao = async (e: Especie, situacao: SituacaoDaEspecie) => {
    const nova = SITUACOES.find((s) => s.id === situacao);
    const saindo = e.situacao === 'lancada';
    if (
      (situacao === 'lancada' || saindo) &&
      !(await confirm({
        title: saindo ? `Tirar ${e.nome} dos clientes?` : `Lançar ${e.nome} para todos?`,
        description: saindo
          ? `Ninguém novo poderá marcar ${e.nome}. A fazenda que já tem continua com ela.`
          : `Todos os clientes passam a poder marcar ${e.nome} na fazenda. Confira antes o limite de ${nomeDaCriacao(e.criacao_limite)} em cada plano: sem limite informado, ela aparece como fora do plano.`,
        confirmText: saindo ? 'Tirar' : 'Lançar',
        cancelText: 'Cancelar',
        variant: saindo ? 'danger' : 'primary',
      }))
    ) {
      return;
    }
    gravar.mutate({
      feito: `${e.nome}: ${nova?.nome.toLowerCase()}.`,
      o: `${e.id}: ${e.situacao} -> ${situacao}`,
      fazer: async () =>
        conferirGravacao(
          await supabase.from('especies').update({ situacao }).eq('id', e.id).select('id')
        ),
    });
  };

  const incluirConta = (id: string) => {
    setNovaConta('');
    if (id) {
      gravar.mutate({
        feito: `${nomeDaConta(id)} entrou no teste.`,
        o: `conta de teste +${id}`,
        fazer: async () =>
          conferirGravacao(
            await supabase
              .from('especies_contas_de_teste')
              .insert({ tenant_id: id })
              .select('tenant_id')
          ),
      });
    }
  };

  const tirarConta = (id: string) =>
    gravar.mutate({
      feito: `${nomeDaConta(id)} saiu do teste.`,
      o: `conta de teste -${id}`,
      fazer: async () =>
        conferirGravacao(
          await supabase
            .from('especies_contas_de_teste')
            .delete()
            .eq('tenant_id', id)
            .select('tenant_id')
        ),
    });

  return (
    <motion.div
      initial={{ opacity: 0, y: 12 }}
      animate={{ opacity: 1, y: 0 }}
      exit={{ opacity: 0, y: -12 }}
      className="saas-view-wrapper management-content"
      style={{ width: '100%', maxWidth: 900 }}
    >
      <section>
        <FormSection title="Quem pode escolher cada criação" marginTop={0} />
        <div style={{ overflowX: 'auto' }}>
          <table className="tabela-quadro">
            <thead>
              <tr>
                <th>Criação</th>
                <th>Limite do plano</th>
                <th>Situação</th>
                <th>Quem escolhe</th>
              </tr>
            </thead>
            <tbody>
              {data.especies.map((e) => (
                <tr key={e.id}>
                  <th scope="row">{e.nome}</th>
                  <td>{nomeDaCriacao(e.criacao_limite)}</td>
                  <td>
                    <select
                      className="tauze-input"
                      style={{ minWidth: 140 }}
                      aria-label={`Situação de ${e.nome}`}
                      value={e.situacao}
                      // o gado é a base do sistema: o banco também recusa
                      disabled={gravar.isPending || e.id === ESPECIE_DO_CADASTRO.especie_id}
                      onChange={(ev) => mudarSituacao(e, ev.target.value as SituacaoDaEspecie)}
                    >
                      {SITUACOES.map((s) => (
                        <option key={s.id} value={s.id}>
                          {s.nome}
                        </option>
                      ))}
                    </select>
                  </td>
                  <td>{SITUACOES.find((s) => s.id === e.situacao)?.quem}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      <section style={{ marginTop: 32 }}>
        <FormSection title="Contas de teste" marginTop={0} />
        <p style={{ margin: '0 0 12px', fontSize: 14, color: 'hsl(var(--text-muted))' }}>
          Estas contas enxergam as criações em teste. Tirar uma conta daqui não apaga nada do que
          ela já cadastrou.
        </p>
        <SearchableSelect
          ariaLabel="Incluir conta de teste"
          placeholder="Escolha uma conta para incluir..."
          value={novaConta}
          disabled={gravar.isPending}
          onChange={incluirConta}
          options={tenantsList
            .filter((t) => !data.contas.includes(t.id))
            .map((t) => ({ value: t.id, label: t.name }))}
        />
        {data.contas.length === 0 ? (
          <p style={{ margin: '12px 0 0', fontSize: 14, color: 'hsl(var(--text-muted))' }}>
            Nenhuma conta de teste.
          </p>
        ) : (
          <table className="tabela-quadro" style={{ marginTop: 12 }}>
            <thead>
              <tr>
                <th>Conta</th>
                <th style={{ width: 60 }}>Ações</th>
              </tr>
            </thead>
            <tbody>
              {data.contas.map((id) => (
                <tr key={id}>
                  <td>{nomeDaConta(id)}</td>
                  <td>
                    <button
                      type="button"
                      className="icon-btn-secondary"
                      aria-label={`Tirar ${nomeDaConta(id)} do teste`}
                      title="Tirar do teste"
                      disabled={gravar.isPending}
                      onClick={() => tirarConta(id)}
                    >
                      <Trash2 size={16} />
                    </button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
    </motion.div>
  );
};
