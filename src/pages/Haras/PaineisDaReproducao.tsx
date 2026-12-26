import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { ClipboardCheck, HeartPulse } from 'lucide-react';
import { SidePanel } from '../../components/Layout/SidePanel';
import { useConfirm } from '../../contexts/ConfirmContext';
import { usePermissions } from '../../hooks/usePermissions';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { supabase } from '../../lib/supabase';
import { salvarControleDaEgua } from '../../lib/harasControle';
import { novaChave } from '../../lib/offlineJobHandlers';
import { getTodayStr } from '../../utils/date';
import {
  diaCurto,
  diasEntre,
  erroDoControle,
  textoDoControle,
  type DadosDoControle,
  type SemenDoHaras,
} from '../../utils/haras';
import { erroDoHaras } from './erroDoHaras';
import { CamposDoControle, controleEmBranco, Opcoes } from './CamposDoControle';
import { Dia, EscolhaDaEgua, Observacao } from './CamposDosPaineis';
import { PainelDaColeta, PainelDaTransferencia } from './PaineisDoEmbriao';
import { PainelDoEmbriaoComprado } from './PainelDoEmbriaoComprado';
import { PainelDoSemen } from './PainelDoSemen';
import { useAcompanhamento, usePrenhezes, useRelerReproducao } from './useReproducaoDoHaras';

/** Sem `eguaId` a pessoa escolhe a égua no próprio painel. */
export type PainelDaReproducao =
  | { tipo: 'controle' | 'ultrassom' | 'coleta'; eguaId?: string }
  | { tipo: 'compra' }
  | { tipo: 'transferencia'; embriaoId: string }
  | { tipo: 'semen'; semen?: SemenDoHaras };

const PainelDoControle: React.FC<{ eguaId?: string; aoFechar: () => void }> = ({
  eguaId,
  aoFechar,
}) => {
  const hoje = getTodayStr();
  const { activeTenantId } = useFarmFilter();
  const reler = useRelerReproducao();
  const { data } = useAcompanhamento();
  const eguas = data?.eguas ?? [];
  const achar = (id: string) => eguas.find((e) => e.id === id) ?? null;
  const [id, setId] = useState(eguaId ?? '');
  const [dia, setDia] = useState(hoje);
  const [dados, setDados] = useState<DadosDoControle>(() => controleEmBranco(achar(eguaId ?? '')));
  const [observacao, setObservacao] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [chave] = useState(novaChave);
  const egua = achar(id);

  const salvar = async () => {
    const erro = !egua
      ? 'Escolha a égua.'
      : !dia || dia > hoje
        ? 'Confira o dia: a data não pode ficar vazia nem ser futura.'
        : erroDoControle(dados, data?.semens);
    if (erro || !egua) {
      toast.error(erro);
      return;
    }
    setSalvando(true);
    try {
      const r = await salvarControleDaEgua({
        tenantId: activeTenantId as string,
        chave,
        egua,
        data: dia,
        dados,
        observacao,
      });
      toast.success(
        r === 'queued'
          ? 'Sem conexão: guardado neste aparelho. Será enviado quando a rede voltar.'
          : `Controle de ${egua.nome} gravado.`
      );
      reler();
      aoFechar();
    } catch (e) {
      toast.error(erroDoHaras(e), { duration: 9000 });
    } finally {
      setSalvando(false);
    }
  };

  const ultimo = egua?.controle_data ? textoDoControle(egua) : null;
  return (
    <SidePanel
      isOpen
      size="medium"
      onClose={aoFechar}
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
      title={eguaId && egua ? `Controle de ${egua.nome}` : 'Lançar controle'}
      subtitle="O que foi visto no ultrassom do cio e o que foi feito."
      icon={ClipboardCheck}
      submitLabel="Gravar controle"
      loading={salvando}
    >
      <section className="tauze-form-section haras-campos">
        <div className="tauze-input-grid grid-col-2">
          {!eguaId && (
            <EscolhaDaEgua
              eguas={eguas}
              valor={id}
              aoMudar={(novo) => {
                const e = achar(novo);
                setId(novo);
                // o garanhão é o de cada égua; o resto do que já foi preenchido fica
                setDados((d) => ({
                  ...d,
                  garanhaoId: e?.garanhao_id ?? '',
                  garanhaoNome: e?.garanhao_nome ?? '',
                  semen: '',
                }));
              }}
            />
          )}
          <Dia valor={dia} aoMudar={setDia} />
        </div>
        {ultimo && egua?.controle_data && (
          <p className="haras-vazio">
            Último controle, {diaCurto(egua.controle_data, hoje)}:{' '}
            {[ultimo.principal, ...ultimo.resto].join(', ')}.
          </p>
        )}
        <CamposDoControle
          key={id}
          egua={egua}
          garanhoes={data?.garanhoes ?? []}
          semens={data?.semens}
          dados={dados}
          aoMudar={(mudou) => setDados((d) => ({ ...d, ...mudou }))}
          planejaGaranhao
        />
        <Observacao valor={observacao} aoMudar={setObservacao} />
      </section>
    </SidePanel>
  );
};

const PainelDoUltrassom: React.FC<{ eguaId?: string; aoFechar: () => void }> = ({
  eguaId,
  aoFechar,
}) => {
  const hoje = getTodayStr();
  const reler = useRelerReproducao();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const { data } = useAcompanhamento();
  const { data: prenhes = [] } = usePrenhezes();
  const vazias = data?.eguas ?? [];
  const [id, setId] = useState(eguaId ?? '');
  const [dia, setDia] = useState(hoje);
  const [resultado, setResultado] = useState<'prenhe' | 'vazia' | ''>('');
  const [gemeos, setGemeos] = useState(false);
  const [dias, setDias] = useState('');
  const [observacao, setObservacao] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [chave] = useState(novaChave);

  const vazia = vazias.find((e) => e.id === id);
  const prenhe = prenhes.find((e) => e.id === id);
  const nome = vazia?.nome ?? prenhe?.nome;
  const contaDe = prenhe
    ? { dia: prenhe.dia_zero, de: 'do início da prenhez' }
    : vazia?.cobertura_metodo === 'TE'
      ? { dia: vazia.dia_zero, de: 'da prenhez, pela idade do embrião' }
      : vazia?.ovulacao
        ? { dia: vazia.ovulacao, de: 'da ovulação' }
        : { dia: vazia?.cobertura_data ?? null, de: 'da cobertura' };

  const salvar = async (forcar = false) => {
    const erro = !nome
      ? 'Escolha a égua.'
      : !dia || dia > hoje
        ? 'Confira o dia: a data não pode ficar vazia nem ser futura.'
        : !resultado
          ? 'Informe se a égua está prenhe ou vazia.'
          : resultado === 'prenhe' && !contaDe.dia && !Number(dias)
            ? 'Informe os dias de prenhez vistos no ultrassom.'
            : null;
    if (erro) {
      toast.error(erro);
      return;
    }
    setSalvando(true);
    const { error } = await supabase.rpc('haras_ultrassom_salvar', {
      p_chave: chave,
      p_dados: {
        animal_id: id,
        data: dia,
        prenhe: resultado === 'prenhe',
        dias: resultado === 'prenhe' && !contaDe.dia ? Number(dias) : null,
        gemeos: resultado === 'prenhe' && gemeos,
        observacao: observacao.trim() || null,
        forcar,
      },
    });
    setSalvando(false);
    if (!error) {
      toast.success(
        resultado === 'prenhe' ? `Prenhez de ${nome} confirmada.` : `${nome} lançada como vazia.`
      );
      reler();
      aoFechar();
      return;
    }
    // regra que só quem aprova pode passar por cima: a mesma do lançamento da reprodução
    if (
      !forcar &&
      error.message.includes('lançar forçado') &&
      can('bovinocultura_reproducao', 'approve')
    ) {
      const ok = await confirm({
        title: 'Lançar fora da regra?',
        description: `${error.message}\n\nVocê tem permissão de aprovação. Confira a égua e o dia antes de forçar.`,
        confirmText: 'Lançar mesmo assim',
      });
      if (ok) {
        await salvar(true);
      }
      return;
    }
    toast.error(erroDoHaras(error), { duration: 9000 });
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
      title={eguaId && nome ? `Ultrassom de ${nome}` : 'Lançar ultrassom'}
      subtitle="Confirma a prenhez e calcula o parto."
      icon={HeartPulse}
      submitLabel="Gravar ultrassom"
      loading={salvando}
    >
      <section className="tauze-form-section haras-campos">
        <div className="tauze-input-grid grid-col-2">
          {!eguaId && <EscolhaDaEgua eguas={[...vazias, ...prenhes]} valor={id} aoMudar={setId} />}
          <Dia valor={dia} aoMudar={setDia} />
        </div>
        {contaDe.dia && dia >= contaDe.dia && (
          <p className="haras-vazio">
            Dia {diasEntre(contaDe.dia, dia)} {contaDe.de}, em {diaCurto(contaDe.dia, hoje)}.
          </p>
        )}
        <Opcoes
          titulo="Resultado"
          valor={resultado}
          opcoes={[
            ['prenhe', 'Prenhe'],
            ['vazia', 'Vazia'],
          ]}
          aoMudar={setResultado}
        />
        {resultado === 'prenhe' && (
          <>
            {nome && !contaDe.dia && (
              <div>
                <label className="tauze-label" htmlFor="painel-dias">
                  Dias de prenhez vistos no ultrassom
                </label>
                <input
                  id="painel-dias"
                  className="tauze-input"
                  inputMode="numeric"
                  maxLength={3}
                  value={dias}
                  onChange={(e) => setDias(e.target.value.replace(/\D/g, ''))}
                />
              </div>
            )}
            <label className="barra-marcar">
              <input
                type="checkbox"
                checked={gemeos}
                onChange={(e) => setGemeos(e.target.checked)}
              />
              Gêmeos
            </label>
          </>
        )}
        <Observacao valor={observacao} aoMudar={setObservacao} />
      </section>
    </SidePanel>
  );
};

export const PaineisDaReproducao: React.FC<{
  painel: PainelDaReproducao | null;
  aoFechar: () => void;
  /** Um painel que leva a outro: o embrião fresco abre a transferência ao gravar. */
  aoAbrir?: (painel: PainelDaReproducao) => void;
}> = ({ painel, aoFechar, aoAbrir }) => {
  switch (painel?.tipo) {
    case 'controle':
      return <PainelDoControle eguaId={painel.eguaId} aoFechar={aoFechar} />;
    case 'ultrassom':
      return <PainelDoUltrassom eguaId={painel.eguaId} aoFechar={aoFechar} />;
    case 'coleta':
      return <PainelDaColeta eguaId={painel.eguaId} aoFechar={aoFechar} />;
    case 'compra':
      return (
        <PainelDoEmbriaoComprado
          aoFechar={aoFechar}
          aoTransferir={(embriaoId) => aoAbrir?.({ tipo: 'transferencia', embriaoId })}
        />
      );
    case 'transferencia':
      return <PainelDaTransferencia embriaoId={painel.embriaoId} aoFechar={aoFechar} />;
    case 'semen':
      return <PainelDoSemen semen={painel.semen} aoFechar={aoFechar} />;
    default:
      return null;
  }
};
