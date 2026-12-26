import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { CalendarCheck, Download, FileText, RotateCcw, Send } from 'lucide-react';
import { DateInput } from '../../components/Form/DateInput';
import { SidePanel } from '../../components/Layout/SidePanel';
import { useConfirm } from '../../contexts/ConfirmContext';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { diaCurto } from '../../utils/haras';
import {
  diaDoLimite,
  mesEDia,
  seloDoPrazo,
  type LinhaPendente,
  type Pendencia,
  type RegraDaRaca,
} from '../../utils/harasRegistros';
import { Observacao } from './CamposDosPaineis';
import { exportarLista } from './exportarLista';
import { baixarLaudoDaColeta } from './laudoDaTransferencia';
import { Celula } from './PecasDaReproducao';
import { useEmbrioes } from './useReproducaoDoHaras';
import { useGravarRegistro } from './useRegistrosDoHaras';

const chaveDo = (p: Pendencia) =>
  (p.embriao_id ?? p.evento_id ?? p.compra_id ?? p.animal_id) as string;

/** Marca o que já foi enviado. O sistema não envia nada à associação: quem envia é a pessoa. */
export const PainelDoEnvio: React.FC<{ linha: LinhaPendente; aoFechar: () => void }> = ({
  linha,
  aoFechar,
}) => {
  const hoje = getTodayStr();
  const { gravar, salvando } = useGravarRegistro();
  const congelado = linha.tipo === 'embriao_congelado';
  // a comunicação da cobertura de um embrião comprado é de quem vendeu
  const deQuemVendeu = linha.tipo === 'cobertura_compra';
  const { data: embrioes } = useEmbrioes(congelado);
  const [foraDaLista, setForaDaLista] = useState<string[]>([]);
  const [dispensado, setDispensado] = useState(false);
  const [dia, setDia] = useState(hoje);
  const [protocolo, setProtocolo] = useState('');
  const [observacao, setObservacao] = useState('');
  const escolhidos = linha.itens.filter((i) => !foraDaLista.includes(chaveDo(i)));
  const varios = linha.itens.length > 1;
  const selo = seloDoPrazo(linha.prazo, hoje);

  const salvar = async () => {
    if (!dispensado && (!dia || dia > hoje)) {
      toast.error('Confira o dia do envio: a data não pode ficar vazia nem ser futura.');
      return;
    }
    const ok = await gravar(
      'haras_registro_enviar',
      {
        p_itens: escolhidos.map(({ tipo, animal_id, evento_id, embriao_id, compra_id }) => ({
          tipo,
          animal_id,
          evento_id,
          embriao_id,
          compra_id,
        })),
        p_dados: { enviado_em: dispensado ? null : dia, dispensado, protocolo, observacao },
      },
      dispensado ? 'Marcado: não vai enviar.' : 'Envio marcado.'
    );
    if (ok) {
      aoFechar();
    }
  };

  const baixarLista = () =>
    exportarLista(
      'excel',
      escolhidos.map((i) => ({
        Egua: i.nome,
        Registro_da_egua: i.registro ?? '',
        Garanhao: i.garanhao ?? '',
        Cobertura: i.dia ? formatDateBR(i.dia) : '',
        Embrioes: i.embrioes ?? '',
        Dono_da_egua: i.dono ?? '',
      })),
      'coberturas_a_comunicar',
      linha.titulo
    );

  const baixarLaudo = async () => {
    const ids = linha.itens.map((i) => i.embriao_id);
    const daColeta = embrioes?.embrioes.filter((e) => ids.includes(e.id)) ?? [];
    if (daColeta.length === 0) {
      toast.error('Não foi possível carregar os dados da coleta. Tente de novo.');
      return;
    }
    try {
      await baixarLaudoDaColeta(daColeta, linha.itens[0].dia);
    } catch {
      toast.error('Não foi possível gerar o laudo. Tente de novo.');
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
      title={linha.titulo}
      subtitle={
        linha.prazo
          ? `${linha.associacao}, até ${formatDateBR(linha.prazo)} (${selo.texto.toLowerCase()}).`
          : (linha.associacao ?? linha.raca)
      }
      icon={Send}
      submitLabel={dispensado ? 'Gravar' : 'Marcar envio'}
      submitDisabled={escolhidos.length === 0}
      submitDisabledHint="Escolha ao menos um."
      loading={salvando}
    >
      <section className="tauze-form-section haras-campos">
        <fieldset className="haras-receptoras">
          <legend className="tauze-label">
            {varios ? `${escolhidos.length} de ${linha.itens.length} neste envio` : 'Neste envio'}
          </legend>
          {linha.itens.map((i) => (
            <label key={chaveDo(i)}>
              {varios && (
                <input
                  type="checkbox"
                  checked={!foraDaLista.includes(chaveDo(i))}
                  onChange={(e) =>
                    setForaDaLista((f) =>
                      e.target.checked ? f.filter((x) => x !== chaveDo(i)) : [...f, chaveDo(i)]
                    )
                  }
                />
              )}
              <Celula
                principal={
                  <strong>
                    {congelado ? i.embrioes : i.nome}
                    {i.registro && ` (${i.registro})`}
                  </strong>
                }
                apoio={[
                  congelado && i.nome,
                  i.dia &&
                    `${linha.tipo === 'nascimento' || linha.tipo === 'vistoria' ? 'nasceu' : 'cobertura'} em ${diaCurto(i.dia, hoje)}`,
                  i.garanhao,
                  !congelado && i.embrioes && `embriões ${i.embrioes}`,
                  i.fornecedor && `comprado de ${i.fornecedor}`,
                  linha.so_dono && i.dono && `dono: ${i.dono}`,
                ]
                  .filter(Boolean)
                  .join(', ')}
              />
            </label>
          ))}
        </fieldset>
        {(linha.tipo === 'cobertura' || congelado) && (
          <div>
            <button
              type="button"
              className="glass-btn secondary"
              onClick={congelado ? baixarLaudo : baixarLista}
            >
              {congelado ? <FileText size={16} /> : <Download size={16} />}
              {congelado ? 'Gerar laudo' : 'Baixar a lista'}
            </button>
          </div>
        )}
        <div>
          <span className="tauze-label" id="envio-feito">
            O que foi feito
          </span>
          <div className="haras-opcoes" role="group" aria-labelledby="envio-feito">
            <button type="button" aria-pressed={!dispensado} onClick={() => setDispensado(false)}>
              {deQuemVendeu ? 'Já foi enviada' : 'Já enviei'}
            </button>
            <button type="button" aria-pressed={dispensado} onClick={() => setDispensado(true)}>
              {deQuemVendeu ? 'Não vai ser enviada' : 'Não vou enviar'}
            </button>
          </div>
        </div>
        {!dispensado && (
          <div className="tauze-input-grid grid-col-2">
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="envio-dia">
                Enviado em
              </label>
              <DateInput
                id="envio-dia"
                className="tauze-input"
                value={dia}
                max={hoje}
                onChange={(e) => setDia(e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="envio-protocolo">
                Protocolo (opcional)
              </label>
              <input
                id="envio-protocolo"
                className="tauze-input"
                maxLength={60}
                value={protocolo}
                onChange={(e) => setProtocolo(e.target.value)}
              />
            </div>
          </div>
        )}
        <Observacao valor={observacao} aoMudar={setObservacao} />
      </section>
    </SidePanel>
  );
};

const OUTRA = '__outra__';

/** Prazos de uma raça. Sem `regra` a pessoa escolhe a raça que ainda não tem prazo. */
export const PainelDosPrazos: React.FC<{
  regra?: RegraDaRaca;
  regras: RegraDaRaca[];
  aoFechar: () => void;
}> = ({ regra, regras, aoFechar }) => {
  const { confirm } = useConfirm();
  const { gravar, salvando } = useGravarRegistro();
  const semPrazo = regras.filter((r) => !r.associacao).map((r) => r.raca);
  const [escolha, setEscolha] = useState(regra?.raca ?? semPrazo[0] ?? OUTRA);
  const [outra, setOutra] = useState('');
  const [f, setF] = useState({
    associacao: regra?.associacao ?? '',
    cobertura_como: regra?.cobertura_como ?? '',
    cobertura_dias: String(regra?.cobertura_dias ?? ''),
    limite_1: diaDoLimite(regra?.cobertura_limite_1 ?? null),
    limite_2: diaDoLimite(regra?.cobertura_limite_2 ?? null),
    nascimento_como: regra?.nascimento_como ?? 'dias',
    nascimento_prazo: String(regra?.nascimento_prazo ?? ''),
    congelado_meses: String(regra?.congelado_meses ?? ''),
    so_dono: regra?.so_dono ?? false,
    perde: regra?.perde ?? false,
  });
  const mudar = (novo: Partial<typeof f>) => setF((a) => ({ ...a, ...novo }));
  const raca = (escolha === OUTRA ? outra : escolha).trim();
  const jaTem =
    !regra && regras.some((r) => r.associacao && r.raca.toLowerCase() === raca.toLowerCase());

  const salvar = async () => {
    const semestre = f.cobertura_como === 'semestre';
    const erro = !raca
      ? 'Informe a raça.'
      : jaTem
        ? `${raca} já tem prazo. Use o lápis na linha dela.`
        : !f.associacao.trim()
          ? 'Informe a associação.'
          : semestre && (!mesEDia(f.limite_1) || !mesEDia(f.limite_2))
            ? 'Informe o último dia de cada semestre assim: 15/08.'
            : f.cobertura_como === 'dias' && !Number(f.cobertura_dias)
              ? 'Informe em quantos dias a cobertura precisa ser comunicada.'
              : !f.cobertura_como && !Number(f.nascimento_prazo)
                ? 'Informe ao menos um prazo: o da cobertura ou o do potro.'
                : null;
    if (erro) {
      toast.error(erro);
      return;
    }
    const ok = await gravar(
      'haras_regra_salvar',
      {
        p_raca: raca,
        p_dados: {
          associacao: f.associacao.trim(),
          cobertura_como: f.cobertura_como || null,
          cobertura_dias: f.cobertura_como === 'dias' ? Number(f.cobertura_dias) : null,
          cobertura_limite_1: semestre ? mesEDia(f.limite_1) : null,
          cobertura_limite_2: semestre ? mesEDia(f.limite_2) : null,
          nascimento_como: Number(f.nascimento_prazo) ? f.nascimento_como : null,
          nascimento_prazo: Number(f.nascimento_prazo) || null,
          congelado_meses: Number(f.congelado_meses) || null,
          so_dono: f.so_dono,
          perde: f.perde,
        },
      },
      `Prazos de ${raca} gravados.`
    );
    if (ok) {
      aoFechar();
    }
  };

  const voltar = async () => {
    const sim = await confirm({
      title: regra?.pronta ? 'Voltar aos prazos do regulamento?' : `Apagar os prazos de ${raca}?`,
      description: regra?.pronta
        ? 'Os prazos que você mudou saem e voltam os que já vêm no sistema.'
        : 'Esta raça fica sem prazo e sem aviso até você informar de novo.',
      confirmText: regra?.pronta ? 'Voltar' : 'Apagar',
    });
    if (
      sim &&
      (await gravar(
        'haras_regra_salvar',
        { p_raca: raca, p_dados: null },
        regra?.pronta ? 'Prazos do regulamento de volta.' : 'Prazos apagados.'
      ))
    ) {
      aoFechar();
    }
  };

  const numero = (id: string, rotulo: string, valor: string, aoMudar: (v: string) => void) => (
    <div className="tauze-field-group">
      <label className="tauze-label" htmlFor={id}>
        {rotulo}
      </label>
      <input
        id={id}
        className="tauze-input"
        inputMode="numeric"
        maxLength={3}
        value={valor}
        onChange={(e) => aoMudar(e.target.value.replace(/\D/g, ''))}
      />
    </div>
  );
  const limite = (id: string, rotulo: string, valor: string, aoMudar: (v: string) => void) => (
    <div className="tauze-field-group">
      <label className="tauze-label" htmlFor={id}>
        {rotulo}
      </label>
      <input
        id={id}
        className="tauze-input"
        maxLength={5}
        placeholder="dia/mês"
        value={valor}
        onChange={(e) => aoMudar(e.target.value.replace(/[^\d/]/g, ''))}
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
      title={regra ? `Prazos de ${regra.raca}` : 'Prazos de outra raça'}
      subtitle="Confira no regulamento da associação. É por eles que o sistema avisa."
      icon={CalendarCheck}
      submitLabel="Gravar prazos"
      loading={salvando}
    >
      <section className="tauze-form-section haras-campos">
        <div className="tauze-input-grid grid-col-2">
          {!regra && (
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="prazo-raca">
                Raça
              </label>
              <select
                id="prazo-raca"
                className="tauze-input"
                value={escolha}
                onChange={(e) => setEscolha(e.target.value)}
              >
                {semPrazo.map((r) => (
                  <option key={r}>{r}</option>
                ))}
                <option value={OUTRA}>Outra raça</option>
              </select>
            </div>
          )}
          {!regra && escolha === OUTRA && (
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="prazo-outra">
                Nome da raça, como está no cadastro
              </label>
              <input
                id="prazo-outra"
                className="tauze-input"
                maxLength={60}
                value={outra}
                onChange={(e) => setOutra(e.target.value)}
              />
            </div>
          )}
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="prazo-associacao">
              Associação
            </label>
            <input
              id="prazo-associacao"
              className="tauze-input"
              maxLength={60}
              value={f.associacao}
              onChange={(e) => mudar({ associacao: e.target.value })}
            />
          </div>
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="prazo-cobertura">
              Comunicação de cobertura
            </label>
            <select
              id="prazo-cobertura"
              className="tauze-input"
              value={f.cobertura_como}
              onChange={(e) => mudar({ cobertura_como: e.target.value as typeof f.cobertura_como })}
            >
              <option value="">Não informar</option>
              <option value="semestre">Uma vez por semestre</option>
              <option value="dias">Dias depois de cada cobertura</option>
            </select>
          </div>
          {f.cobertura_como === 'dias' &&
            numero('prazo-cobertura-dias', 'Quantos dias', f.cobertura_dias, (v) =>
              mudar({ cobertura_dias: v })
            )}
        </div>
        {f.cobertura_como === 'semestre' && (
          <div className="tauze-input-grid grid-col-2">
            {limite('prazo-limite-1', 'Último dia, coberturas de jan. a jun.', f.limite_1, (v) =>
              mudar({ limite_1: v })
            )}
            {limite('prazo-limite-2', 'Último dia, coberturas de jul. a dez.', f.limite_2, (v) =>
              mudar({ limite_2: v })
            )}
          </div>
        )}
        <div className="tauze-input-grid grid-col-2">
          {numero(
            'prazo-potro',
            'Registro do potro (vazio se não souber)',
            f.nascimento_prazo,
            (v) => mudar({ nascimento_prazo: v })
          )}
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="prazo-potro-como">
              Contado em
            </label>
            <select
              id="prazo-potro-como"
              className="tauze-input"
              value={f.nascimento_como}
              onChange={(e) =>
                mudar({ nascimento_como: e.target.value as typeof f.nascimento_como })
              }
            >
              <option value="dias">Dias depois do nascimento</option>
              <option value="meses">Meses depois do nascimento</option>
              <option value="meses_fim_do_mes">Meses depois do fim do mês em que nasceu</option>
            </select>
          </div>
        </div>
        <div className="tauze-input-grid grid-col-2">
          {numero(
            'prazo-congelado',
            'Laudo do embrião congelado, em meses (opcional)',
            f.congelado_meses,
            (v) => mudar({ congelado_meses: v })
          )}
        </div>
        <label className="haras-marca">
          <input
            type="checkbox"
            checked={f.so_dono}
            onChange={(e) => mudar({ so_dono: e.target.checked })}
          />
          Só o dono da égua pode comunicar a cobertura
        </label>
        <label className="haras-marca">
          <input
            type="checkbox"
            checked={f.perde}
            onChange={(e) => mudar({ perde: e.target.checked })}
          />
          Fora do prazo, a associação não registra o potro
        </label>
        {regra?.fonte && <p className="haras-vazio">{regra.fonte}.</p>}
        {regra?.da_conta && (
          <div>
            <button type="button" className="glass-btn secondary" onClick={voltar}>
              <RotateCcw size={16} />
              {regra.pronta ? 'Voltar aos prazos do regulamento' : 'Apagar estes prazos'}
            </button>
          </div>
        )}
      </section>
    </SidePanel>
  );
};
