import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { FlaskConical, Repeat } from 'lucide-react';
import { CampoTecnico } from '../../components/Forms/CampoTecnico';
import { SidePanel } from '../../components/Layout/SidePanel';
import { getTodayStr } from '../../utils/date';
import {
  aptidaoDaReceptora,
  diaCurto,
  diasEntre,
  type AptidaoDaReceptora,
} from '../../utils/haras';
import { CampoDoGaranhao, Opcoes } from './CamposDoControle';
import { Dia, EscolhaDaEgua, Observacao } from './CamposDosPaineis';
import { useGravarNoHaras } from './useGravarNoHaras';
import { useAcompanhamento, useEmbrioes } from './useReproducaoDoHaras';

const Veterinario: React.FC<{ valor: string; aoMudar: (nome: string) => void }> = ({
  valor,
  aoMudar,
}) => (
  <div className="tauze-field-group">
    <div className="tauze-label">Veterinário responsável</div>
    <CampoTecnico value={valor} onChange={aoMudar} />
  </div>
);

const QUANTIDADES = ['0', '1', '2', '3'] as const;
type Quantidade = (typeof QUANTIDADES)[number] | 'mais';

export const PainelDaColeta: React.FC<{ eguaId?: string; aoFechar: () => void }> = ({
  eguaId,
  aoFechar,
}) => {
  const hoje = getTodayStr();
  const { data } = useAcompanhamento();
  const { gravar, salvando } = useGravarNoHaras();
  const doadoras = (data?.eguas ?? []).filter((e) => e.papel !== 'receptora');
  const achar = (id: string) => doadoras.find((e) => e.id === id);
  const [id, setId] = useState(eguaId ?? '');
  const [dia, setDia] = useState(hoje);
  const [quantidade, setQuantidade] = useState<Quantidade | ''>('');
  const [outra, setOutra] = useState('');
  const [congelar, setCongelar] = useState(false);
  const [veterinario, setVeterinario] = useState('');
  const [garanhao, setGaranhao] = useState(() => ({
    id: achar(eguaId ?? '')?.garanhao_id ?? '',
    nome: achar(eguaId ?? '')?.garanhao_nome ?? '',
  }));
  const [observacao, setObservacao] = useState('');
  const egua = achar(id);
  const total = quantidade === 'mais' ? Number(outra) : quantidade === '' ? null : +quantidade;

  const salvar = async () => {
    const erro = !egua
      ? 'Escolha a doadora.'
      : !dia || dia > hoje
        ? 'Confira o dia: a data não pode ficar vazia nem ser futura.'
        : total === null || (quantidade === 'mais' && !total)
          ? 'Informe quantos embriões vieram na coleta.'
          : !garanhao.nome.trim()
            ? 'Informe o garanhão.'
            : null;
    if (erro || !egua) {
      toast.error(erro);
      return;
    }
    const r = await gravar<{ codigos?: string[] }>('haras_coleta_salvar', {
      doadora_id: id,
      data: dia,
      embrioes: total,
      congelar: !!total && congelar,
      garanhao_id: garanhao.id || null,
      garanhao_nome: garanhao.nome.trim(),
      veterinario: veterinario.trim() || null,
      observacao: observacao.trim() || null,
    });
    if (r) {
      toast.success(
        total ? `Coleta gravada: ${(r.codigos ?? []).join(', ')}.` : 'Coleta sem embrião gravada.'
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
      title={eguaId && egua ? `Coleta de ${egua.nome}` : 'Nova coleta'}
      subtitle="Cada embrião recebe um código. O ciclo da doadora termina aqui."
      icon={FlaskConical}
      submitLabel="Gravar coleta"
      loading={salvando}
    >
      <section className="tauze-form-section haras-campos">
        <div className="tauze-input-grid grid-col-2">
          {!eguaId && (
            <EscolhaDaEgua
              rotulo="Doadora"
              eguas={doadoras}
              valor={id}
              aoMudar={(novo) => {
                const e = achar(novo);
                setId(novo);
                setGaranhao({ id: e?.garanhao_id ?? '', nome: e?.garanhao_nome ?? '' });
              }}
            />
          )}
          <Dia valor={dia} aoMudar={setDia} />
        </div>
        {egua?.ovulacao && dia >= egua.ovulacao && (
          <p className="haras-vazio">
            Dia {diasEntre(egua.ovulacao, dia)} da ovulação, em {diaCurto(egua.ovulacao, hoje)}.
          </p>
        )}
        <Opcoes
          titulo="Embriões na coleta"
          valor={quantidade}
          opcoes={[
            ['0', 'Nenhum'],
            ['1', '1'],
            ['2', '2'],
            ['3', '3'],
            ['mais', 'Mais'],
          ]}
          aoMudar={setQuantidade}
        />
        {quantidade === 'mais' && (
          <div>
            <label className="tauze-label" htmlFor="coleta-quantos">
              Quantos embriões
            </label>
            <input
              id="coleta-quantos"
              className="tauze-input"
              inputMode="numeric"
              maxLength={2}
              value={outra}
              onChange={(e) => setOutra(e.target.value.replace(/\D/g, ''))}
            />
          </div>
        )}
        {!!total && (
          <label className="barra-marcar">
            <input
              type="checkbox"
              checked={congelar}
              onChange={(e) => setCongelar(e.target.checked)}
            />
            Congelar
          </label>
        )}
        <CampoDoGaranhao
          key={id}
          rotulo="Garanhão"
          tipoDaEgua={egua?.tipo_id ?? null}
          garanhoes={data?.garanhoes ?? []}
          id={garanhao.id}
          nome={garanhao.nome}
          aoMudar={(novo, nome) => setGaranhao({ id: novo, nome })}
        />
        <Veterinario valor={veterinario} aoMudar={setVeterinario} />
        <Observacao valor={observacao} aoMudar={setObservacao} />
      </section>
    </SidePanel>
  );
};

const ORDEM: Record<AptidaoDaReceptora['nivel'], number> = { pronta: 0, aviso: 1, nao: 2 };
const TOM = { pronta: 'active', aviso: 'warning', nao: 'neutral' } as const;

export const PainelDaTransferencia: React.FC<{ embriaoId: string; aoFechar: () => void }> = ({
  embriaoId,
  aoFechar,
}) => {
  const hoje = getTodayStr();
  const { data } = useEmbrioes();
  const { gravar, salvando } = useGravarNoHaras();
  const embriao = data?.embrioes.find((e) => e.id === embriaoId);
  const [dia, setDia] = useState(hoje);
  const [veterinario, setVeterinario] = useState(embriao?.coleta_vet ?? '');
  const [receptora, setReceptora] = useState('');
  const [observacao, setObservacao] = useState('');
  const receptoras = (data?.receptoras ?? [])
    .filter((r) => r.id !== embriao?.doadora_id)
    .map((r) => ({ ...r, aptidao: aptidaoDaReceptora(r, dia || hoje) }))
    .sort((a, b) => ORDEM[a.aptidao.nivel] - ORDEM[b.aptidao.nivel]);
  const escolhida = receptoras.find((r) => r.id === receptora && r.aptidao.nivel !== 'nao');
  if (!embriao) {
    return null;
  }

  const salvar = async () => {
    const erro =
      !dia || dia > hoje
        ? 'Confira o dia: a data não pode ficar vazia nem ser futura.'
        : embriao.coletado_em && dia < embriao.coletado_em
          ? 'A transferência não pode ser antes da coleta.'
          : !escolhida
            ? 'Escolha a receptora.'
            : null;
    if (erro || !escolhida) {
      toast.error(erro);
      return;
    }
    const r = await gravar('haras_embriao_transferir', {
      embriao_id: embriaoId,
      receptora_id: escolhida.id,
      data: dia,
      veterinario: veterinario.trim() || null,
      observacao: observacao.trim() || null,
    });
    if (r) {
      toast.success(`${embriao.codigo} transferido para ${escolhida.nome}.`);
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
      title={`Transferir ${embriao.codigo}`}
      subtitle={`${embriao.doadora_nome} × ${embriao.garanhao_nome}`}
      icon={Repeat}
      submitLabel="Gravar transferência"
      loading={salvando}
    >
      <section className="tauze-form-section haras-campos">
        <div className="tauze-input-grid grid-col-2">
          <Dia valor={dia} aoMudar={setDia} />
          <Veterinario valor={veterinario} aoMudar={setVeterinario} />
        </div>
        <fieldset className="haras-receptoras">
          <legend className="tauze-label">Receptora</legend>
          {receptoras.length === 0 && (
            <p className="haras-vazio">
              Nenhuma receptora no plantel. Na ficha da égua, escolha o papel “Receptora”.
            </p>
          )}
          {receptoras.map((r) => (
            <label key={r.id} data-fora={r.aptidao.nivel === 'nao' || undefined}>
              <input
                type="radio"
                name="receptora"
                value={r.id}
                checked={escolhida?.id === r.id}
                disabled={r.aptidao.nivel === 'nao'}
                onChange={() => setReceptora(r.id)}
              />
              <span className="haras-celula">
                <strong>{r.nome}</strong>
                <span className="sub-meta">{r.aptidao.detalhe}</span>
              </span>
              <span className={`status-pill selo-do-haras ${TOM[r.aptidao.nivel]}`}>
                {r.aptidao.selo}
              </span>
            </label>
          ))}
        </fieldset>
        <Observacao valor={observacao} aoMudar={setObservacao} />
        <p className="haras-vazio">
          O laudo da transferência sai pronto para o veterinário assinar, com coleta, transferência
          e receptora.
        </p>
      </section>
    </SidePanel>
  );
};
