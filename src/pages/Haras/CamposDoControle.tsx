import React from 'react';
import { Minus, Plus } from 'lucide-react';
import {
  chaveDoSemen,
  cobriuAgora,
  FOLICULO_MAX,
  FOLICULO_MIN,
  FRESCO,
  NOME_DO_FEITO,
  semensDoGaranhao,
  type DadosDoControle,
  type EdemaDoUtero,
  type EguaAcompanhada,
  type FeitoNoControle,
  type GaranhaoDoHaras,
  type SemenEmEstoque,
} from '../../utils/haras';

/** Botões lado a lado, uma escolha só: servem no computador e no celular. */
export function Opcoes<V extends string>({
  titulo,
  valor,
  opcoes,
  aoMudar,
}: {
  titulo: string;
  valor: V | '';
  opcoes: readonly (readonly [V, string])[];
  aoMudar: (v: V) => void;
}) {
  return (
    <div role="group" aria-label={titulo}>
      <div className="tauze-label">{titulo}</div>
      <div className="haras-opcoes" data-quatro={opcoes.length === 4 || undefined}>
        {opcoes.map(([v, texto]) => (
          <button key={v} type="button" aria-pressed={valor === v} onClick={() => aoMudar(v)}>
            {texto}
          </button>
        ))}
      </div>
    </div>
  );
}

const EDEMA: [EdemaDoUtero, string][] = [
  ['nao', 'Não'],
  ['leve', 'Leve'],
  ['forte', 'Forte'],
];
const FEITO = (['nada', 'induziu', 'inseminou', 'cobriu'] as FeitoNoControle[]).map(
  (f) => [f, NOME_DO_FEITO[f]] as const
);
/** Sem medida anterior, o "+" começa perto de onde o folículo passa a interessar. */
const PRIMEIRA_MEDIDA = 30;
const DE_FORA = 'de-fora';

export const controleEmBranco = (egua?: EguaAcompanhada | null): DadosDoControle => ({
  foliculo: '',
  edema: '',
  ovulou: false,
  feito: 'nada',
  garanhaoId: egua?.garanhao_id ?? '',
  garanhaoNome: egua?.garanhao_nome ?? '',
  semen: '',
  doses: '1',
});

interface Props {
  egua: EguaAcompanhada | null;
  garanhoes: GaranhaoDoHaras[];
  semens?: SemenEmEstoque[];
  dados: DadosDoControle;
  aoMudar: (mudou: Partial<DadosDoControle>) => void;
  /** No computador o garanhão pode ser planejado antes; no Campo só aparece na hora de cobrir. */
  planejaGaranhao?: boolean;
}

/** O que se vê e se faz no controle da égua: os mesmos campos na tela do Haras e no Campo. */
export const CamposDoControle: React.FC<Props> = ({
  egua,
  garanhoes,
  semens,
  dados,
  aoMudar,
  planejaGaranhao = false,
}) => {
  const cobre = cobriuAgora(dados.feito);
  const guardados = dados.feito === 'inseminou' ? semensDoGaranhao(semens, dados) : [];
  const passo = (soma: number) => {
    const atual = Number(dados.foliculo) || 0;
    const novo = atual ? atual + soma : egua?.foliculo_mm || PRIMEIRA_MEDIDA;
    aoMudar({ foliculo: String(Math.min(FOLICULO_MAX, Math.max(FOLICULO_MIN, novo))) });
  };
  return (
    <>
      <div>
        <label className="tauze-label" htmlFor="controle-foliculo">
          Maior folículo, em mm
        </label>
        <div className="haras-medida">
          <button
            type="button"
            aria-label="Diminuir o folículo"
            disabled={dados.ovulou}
            onClick={() => passo(-1)}
          >
            <Minus size={20} />
          </button>
          <input
            id="controle-foliculo"
            className="tauze-input"
            inputMode="numeric"
            autoComplete="off"
            maxLength={2}
            placeholder={dados.ovulou ? 'já rompeu' : 'mm'}
            disabled={dados.ovulou}
            value={dados.ovulou ? '' : dados.foliculo}
            onChange={(e) => aoMudar({ foliculo: e.target.value.replace(/\D/g, '') })}
          />
          <button
            type="button"
            aria-label="Aumentar o folículo"
            disabled={dados.ovulou}
            onClick={() => passo(1)}
          >
            <Plus size={20} />
          </button>
        </div>
      </div>
      <Opcoes
        titulo="Edema no útero"
        valor={dados.edema}
        opcoes={EDEMA}
        aoMudar={(edema) => aoMudar({ edema })}
      />
      <Opcoes
        titulo="Ovulou?"
        valor={dados.ovulou ? 'sim' : 'nao'}
        opcoes={[
          ['nao', 'Ainda não'],
          ['sim', 'Sim'],
        ]}
        aoMudar={(v) => aoMudar({ ovulou: v === 'sim' })}
      />
      <Opcoes
        titulo="O que fez agora"
        valor={dados.feito}
        opcoes={FEITO}
        aoMudar={(feito) => aoMudar({ feito })}
      />
      {(cobre || (planejaGaranhao && egua?.papel !== 'receptora')) && (
        <CampoDoGaranhao
          rotulo={cobre ? 'Garanhão' : 'Garanhão escolhido para ela (opcional)'}
          tipoDaEgua={egua?.tipo_id ?? null}
          garanhoes={garanhoes}
          id={dados.garanhaoId}
          nome={dados.garanhaoNome}
          aoMudar={(garanhaoId, garanhaoNome) => aoMudar({ garanhaoId, garanhaoNome, semen: '' })}
        />
      )}
      {guardados.length > 0 && (
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="controle-semen">
              Sêmen usado
            </label>
            <select
              id="controle-semen"
              className="tauze-input"
              value={dados.semen}
              onChange={(e) => aoMudar({ semen: e.target.value })}
            >
              <option value="">Escolha</option>
              <option value={FRESCO}>Fresco, sem baixa no estoque</option>
              {guardados.map((s) => (
                <option key={chaveDoSemen(s)} value={chaveDoSemen(s)}>
                  {[
                    !s.garanhao_nome && s.nome,
                    s.deposito,
                    `${s.doses.toLocaleString('pt-BR')} ${s.doses === 1 ? 'dose' : 'doses'}`,
                  ]
                    .filter(Boolean)
                    .join(' · ')}
                </option>
              ))}
            </select>
          </div>
          {dados.semen && dados.semen !== FRESCO && (
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="controle-doses">
                Doses usadas
              </label>
              <input
                id="controle-doses"
                className="tauze-input"
                inputMode="numeric"
                maxLength={2}
                value={dados.doses}
                onChange={(e) => aoMudar({ doses: e.target.value.replace(/\D/g, '') })}
              />
            </div>
          )}
        </div>
      )}
    </>
  );
};

export const CampoDoGaranhao: React.FC<{
  rotulo: string;
  tipoDaEgua: string | null;
  garanhoes: GaranhaoDoHaras[];
  id: string;
  nome: string;
  aoMudar: (id: string, nome: string) => void;
}> = ({ rotulo, tipoDaEgua, garanhoes, id, nome, aoMudar }) => {
  const escolhido = garanhoes.find((g) => g.id === id);
  const [deFora, setDeFora] = React.useState(!escolhido && !!nome);
  const semLista = garanhoes.length === 0;
  const muar = !!escolhido?.tipo_id && !!tipoDaEgua && escolhido.tipo_id !== tipoDaEgua;
  return (
    <div>
      <label className="tauze-label" htmlFor="controle-garanhao">
        {rotulo}
      </label>
      {!semLista && (
        <select
          id="controle-garanhao"
          className="tauze-input"
          value={escolhido ? id : deFora ? DE_FORA : ''}
          onChange={(e) => {
            const g = garanhoes.find((x) => x.id === e.target.value);
            setDeFora(e.target.value === DE_FORA);
            aoMudar(g?.id ?? '', g?.nome ?? '');
          }}
        >
          <option value="">Escolha</option>
          {garanhoes.map((g) => (
            <option key={g.id} value={g.id}>
              {g.nome}
              {g.tipo_id === 'jumento' ? ' (jumento)' : ''}
            </option>
          ))}
          <option value={DE_FORA}>De fora, escrever o nome</option>
        </select>
      )}
      {(semLista || (deFora && !escolhido)) && (
        <input
          id={semLista ? 'controle-garanhao' : undefined}
          aria-label={semLista ? undefined : 'Nome do garanhão de fora'}
          className="tauze-input"
          placeholder="Nome do garanhão"
          maxLength={120}
          value={nome}
          onChange={(e) => aoMudar('', e.target.value)}
        />
      )}
      {muar && <p className="haras-vazio">A cria será muar.</p>}
    </div>
  );
};
