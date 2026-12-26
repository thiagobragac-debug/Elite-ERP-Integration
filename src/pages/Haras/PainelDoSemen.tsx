import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { Snowflake } from 'lucide-react';
import { SidePanel } from '../../components/Layout/SidePanel';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { supabase } from '../../lib/supabase';
import { getTodayStr } from '../../utils/date';
import type { SemenDoHaras } from '../../utils/haras';
import { CampoDoGaranhao } from './CamposDoControle';
import { Dia } from './CamposDosPaineis';
import { useGravarNoHaras } from './useGravarNoHaras';
import { useAcompanhamento } from './useReproducaoDoHaras';

const useDepositos = () => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: ['haras_depositos', activeTenantId, activeFarmId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      let q = supabase
        .from('depositos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId as string)
        .is('deleted_at', null)
        .order('nome');
      if (activeFarmId) {
        q = q.eq('fazenda_id', activeFarmId);
      }
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data ?? []) as { id: string; nome: string }[];
    },
  });
};

/** Doses que entram no estoque: do garanhão da casa ou compradas. Sem `semen`, o servidor acha ou abre o cadastro. */
export const PainelDoSemen: React.FC<{ semen?: SemenDoHaras; aoFechar: () => void }> = ({
  semen,
  aoFechar,
}) => {
  const hoje = getTodayStr();
  const { data } = useAcompanhamento();
  const { data: depositos = [], isLoading } = useDepositos();
  const { gravar, salvando } = useGravarNoHaras();
  const [garanhao, setGaranhao] = useState({
    id: semen?.garanhao_id ?? '',
    nome: semen?.garanhao_nome ?? '',
  });
  const [doses, setDoses] = useState('');
  const [valor, setValor] = useState('');
  const [escolhido, setDeposito] = useState(semen?.depositos[0]?.id ?? '');
  const [partida, setPartida] = useState('');
  const [dia, setDia] = useState(hoje);
  // um depósito só: já vem escolhido
  const deposito = escolhido || (depositos.length === 1 ? depositos[0].id : '');
  const soGaranhao = !!semen && !doses;

  const salvar = async () => {
    const preco = Number(valor.replace(/\./g, '').replace(',', '.'));
    const erro = !garanhao.nome.trim()
      ? 'Informe de qual garanhão é o sêmen.'
      : soGaranhao
        ? null
        : !(Number(doses) > 0)
          ? 'Informe quantas doses entraram.'
          : !deposito
            ? 'Escolha onde as doses ficam guardadas.'
            : !(preco > 0)
              ? 'Informe o valor de cada dose: é o custo que vai para a égua.'
              : !dia || dia > hoje
                ? 'Confira o dia: a data não pode ficar vazia nem ser futura.'
                : null;
    if (erro) {
      toast.error(erro);
      return;
    }
    const r = await gravar('haras_semen_guardar', {
      produto_id: semen?.id ?? null,
      garanhao_id: garanhao.id || null,
      garanhao_nome: garanhao.nome.trim(),
      ...(soGaranhao
        ? {}
        : { doses: Number(doses), deposito_id: deposito, valor_dose: preco, partida, data: dia }),
    });
    if (r) {
      toast.success(
        soGaranhao ? 'Garanhão do sêmen gravado.' : `Doses de ${garanhao.nome.trim()} guardadas.`
      );
      aoFechar();
    }
  };

  return (
    <SidePanel
      isOpen
      size="medium"
      onClose={aoFechar}
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
      title={semen ? semen.nome : 'Guardar sêmen'}
      subtitle="As doses entram no Estoque e baixam sozinhas na inseminação."
      icon={Snowflake}
      submitLabel="Gravar"
      loading={salvando}
    >
      <section className="tauze-form-section haras-campos">
        <CampoDoGaranhao
          rotulo="Garanhão"
          tipoDaEgua={null}
          garanhoes={data?.garanhoes ?? []}
          id={garanhao.id}
          nome={garanhao.nome}
          aoMudar={(id, nome) => setGaranhao({ id, nome })}
        />
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="semen-doses">
              {semen ? 'Doses que entraram (opcional)' : 'Doses'}
            </label>
            <input
              id="semen-doses"
              className="tauze-input"
              inputMode="numeric"
              maxLength={4}
              value={doses}
              onChange={(e) => setDoses(e.target.value.replace(/\D/g, ''))}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="semen-valor">
              Valor de cada dose, em R$
            </label>
            <input
              id="semen-valor"
              className="tauze-input"
              inputMode="decimal"
              maxLength={12}
              placeholder="0,00"
              value={valor}
              onChange={(e) => setValor(e.target.value.replace(/[^\d.,]/g, ''))}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="semen-deposito">
              Onde fica
            </label>
            <select
              id="semen-deposito"
              className="tauze-input"
              value={deposito}
              onChange={(e) => setDeposito(e.target.value)}
            >
              <option value="">Escolha</option>
              {depositos.map((d) => (
                <option key={d.id} value={d.id}>
                  {d.nome}
                </option>
              ))}
            </select>
          </div>
          <Dia valor={dia} aoMudar={setDia} />
        </div>
        {!isLoading && depositos.length === 0 && (
          <p className="haras-vazio">
            Nenhum depósito cadastrado nesta fazenda. Cadastre o botijão em Estoque, Depósitos.
          </p>
        )}
        <div>
          <label className="tauze-label" htmlFor="semen-partida">
            Partida (opcional)
          </label>
          <input
            id="semen-partida"
            className="tauze-input"
            maxLength={40}
            value={partida}
            onChange={(e) => setPartida(e.target.value)}
          />
        </div>
      </section>
    </SidePanel>
  );
};
