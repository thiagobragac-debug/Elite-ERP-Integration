import React, { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { FlaskConical } from 'lucide-react';
import { DateInput } from '../../components/Form/DateInput';
import { SidePanel } from '../../components/Layout/SidePanel';
import { RACAS_POR_ESPECIE } from '../../constants/especies';
import { useTenantFarm } from '../../contexts/TenantContext';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import { usePermissions } from '../../hooks/usePermissions';
import { atualizarCadastro } from '../../lib/cadastrosAtualizados';
import { supabase } from '../../lib/supabase';
import { calculateIdadeMeses, STATUS_REBANHO_VIVO, statusDoAnimal } from '../../utils/animalUtils';
import { formatDateBR, getTodayStr, somarDiasData } from '../../utils/date';
import { formatCurrency } from '../../utils/format';
import { somarMesesData, type ModoDaCompra } from '../../utils/haras';
import { regraDaRaca } from '../../utils/harasRegistros';
import { numeroBr } from '../../utils/numeroDigitado';
import { lerTudo } from '../../utils/supabasePaging';
import { CampoDoGaranhao } from './CamposDoControle';
import { erroDoArquivo, guardarDocumentoDaCompra } from './gravarArquivos';
import { useGravarNoHaras } from './useGravarNoHaras';
import { useRegistros } from './useRegistrosDoHaras';
import { CHAVE_DO_HARAS, useAcompanhamento, useRelerReproducao } from './useReproducaoDoHaras';

type Pagamento = 'conta' | 'lancado' | 'sem';

const MODOS: [ModoDaCompra, string, string][] = [
  ['congelado', 'Congelado', 'fica guardado até transferir'],
  ['fresco', 'Fresco', 'abre a transferência ao gravar'],
  ['receptora', 'Já na receptora', 'a égua veio prenhe'],
];
const PAGAMENTOS: [Pagamento, string][] = [
  ['conta', 'Criar conta a pagar'],
  ['lancado', 'Já lancei no Financeiro'],
  ['sem', 'Não teve pagamento'],
];
const MAX_EMBRIOES = 20;
const IDADE_MIN = 5;
const IDADE_MAX = 12;
/** A prenhez só aparece no ultrassom a partir do 14º dia. */
const DIA_DO_ULTRASSOM = 14;
const OUTRO = 'outro';
const SEM_RACA = 'Sem raça definida';
const ARQUIVOS_ACEITOS = '.pdf,.jpg,.jpeg,.png,.webp';

/** Uma escolha só, com a explicação embaixo de cada opção. */
function Cartoes<V extends string>({
  titulo,
  valor,
  opcoes,
  aoMudar,
}: {
  titulo: string;
  valor: V;
  opcoes: readonly (readonly [V, string, string?])[];
  aoMudar: (v: V) => void;
}) {
  return (
    <fieldset className="haras-receptoras haras-cartoes">
      <legend className="tauze-label">{titulo}</legend>
      {opcoes.map(([v, nome, apoio]) => (
        <label key={v}>
          <input
            type="radio"
            name={titulo}
            value={v}
            checked={valor === v}
            onChange={() => aoMudar(v)}
          />
          <span className="haras-celula">
            <strong>{nome}</strong>
            {apoio && <span className="sub-meta">{apoio}</span>}
          </span>
        </label>
      ))}
    </fieldset>
  );
}

const Secao: React.FC<{ titulo: string; children: React.ReactNode }> = ({ titulo, children }) => (
  <section className="tauze-form-section haras-campos haras-secao" aria-label={titulo}>
    <h3>{titulo}</h3>
    {children}
  </section>
);

const Campo: React.FC<{ id: string; rotulo: string; children: React.ReactNode }> = ({
  id,
  rotulo,
  children,
}) => (
  <div className="tauze-field-group">
    <label className="tauze-label" htmlFor={id}>
      {rotulo}
    </label>
    {children}
  </div>
);

const Papel: React.FC<{
  rotulo: string;
  arquivo: File | null;
  aoMudar: (arquivo: File) => void;
}> = ({ rotulo, arquivo, aoMudar }) => (
  <div className="haras-papel">
    <span className="haras-celula">
      <strong>{rotulo}</strong>
      <span className="sub-meta">{arquivo?.name ?? 'falta anexar'}</span>
    </span>
    <label className="glass-btn secondary haras-acao">
      {arquivo ? 'Trocar' : 'Anexar'}
      <input
        type="file"
        aria-label={`${arquivo ? 'Trocar' : 'Anexar'}: ${rotulo}`}
        accept={ARQUIVOS_ACEITOS}
        onChange={(e) => {
          const novo = e.target.files?.[0];
          const erro = novo && erroDoArquivo(novo);
          if (erro) {
            toast.error(erro);
          } else if (novo) {
            aoMudar(novo);
          }
          e.target.value = '';
        }}
      />
    </label>
  </div>
);

const useFornecedores = (conta: string | null) =>
  useQuery({
    queryKey: ['haras_fornecedores', conta],
    enabled: !!conta,
    queryFn: async () => {
      const { data, error } = await lerTudo<{ id: string; nome: string }>(
        supabase
          .from('parceiros')
          .select('id, nome')
          .eq('tenant_id', conta as string)
          .eq('is_supplier', true)
          .order('nome')
          .order('id')
      );
      if (error) {
        throw error;
      }
      return data;
    },
  });

interface EguaDoPlantel {
  id: string;
  nome: string | null;
  brinco: string;
  raca: string | null;
  status: string | null;
  haras_papel: string | null;
  situacao_reprodutiva: string | null;
  data_nascimento: string | null;
}

/** Potra não chega prenhe. Entre esta idade e os 30 meses da receptora, o banco avisa e deixa confirmar. */
const MESES_PARA_CHEGAR_PRENHE = 24;

/** Éguas que podem ter chegado com o embrião: receptoras ou sem papel escolhido, e ainda sem prenhez lançada. */
const useEguasQueChegaram = (conta: string | null, fazenda: string | null, ligado: boolean) =>
  useQuery({
    queryKey: [CHAVE_DO_HARAS, 'eguas-que-chegaram', conta, fazenda],
    enabled: ligado && !!conta,
    queryFn: async () => {
      let q = supabase
        .from('animais')
        .select(
          'id, nome, brinco, raca, status, haras_papel, situacao_reprodutiva, data_nascimento'
        )
        .eq('tenant_id', conta as string)
        .eq('especie_id', 'equino')
        .eq('haras_uso', 'criacao')
        .eq('sexo', 'F')
        .is('deleted_at', null)
        .order('nome')
        .order('id');
      if (fazenda) {
        q = q.eq('fazenda_id', fazenda);
      }
      const { data, error } = await lerTudo<EguaDoPlantel>(q);
      if (error) {
        throw error;
      }
      return data.filter(
        (e) =>
          (STATUS_REBANHO_VIVO as readonly string[]).includes(statusDoAnimal(e.status)) &&
          (!e.haras_papel || e.haras_papel === 'receptora') &&
          e.situacao_reprodutiva !== 'PRENHA' &&
          (!e.data_nascimento || calculateIdadeMeses(e.data_nascimento) >= MESES_PARA_CHEGAR_PRENHE)
      );
    },
  });

export const PainelDoEmbriaoComprado: React.FC<{
  aoFechar: () => void;
  aoTransferir: (embriaoId: string) => void;
}> = ({ aoFechar, aoTransferir }) => {
  const hoje = getTodayStr();
  const { can } = usePermissions();
  const { activeTenantId, activeFarmId, farms } = useTenantFarm();
  const { gravar, salvando } = useGravarNoHaras();
  const reler = useRelerReproducao();
  const queryClient = useQueryClient();
  const { diasGestacao } = useParametrosPecuaria();
  const { data: acompanhamento } = useAcompanhamento();
  const { data: registros } = useRegistros();
  const { data: fornecedores = [] } = useFornecedores(activeTenantId);
  const criaConta = can('financeiro', 'write');
  const anexa = can('bovinocultura_animais', 'write');
  const [enviando, setEnviando] = useState(false);
  const [modo, setModo] = useState<ModoDaCompra>('congelado');
  const [garanhao, setGaranhao] = useState({ id: '', nome: '' });
  const [pagamento, setPagamento] = useState<Pagamento>(criaConta ? 'conta' : 'lancado');
  const [papeis, setPapeis] = useState<{ nota: File | null; laudo: File | null }>({
    nota: null,
    laudo: null,
  });
  const [f, setF] = useState({
    fazenda: '',
    doadora: '',
    registro: '',
    raca: '',
    quantos: '1',
    coleta: '',
    idade: '7',
    cobertura: '',
    guardado: '',
    receptora: '',
    transferencia: '',
    exame: '',
    fornecedor: '',
    fornecedorNome: '',
    compra: hoje,
    valor: '',
    vencimento: '',
  });
  const mudar = (novo: Partial<typeof f>) => setF((a) => ({ ...a, ...novo }));

  const pronta = modo === 'receptora';
  const { data: eguas = [], isLoading: lendoEguas } = useEguasQueChegaram(
    activeTenantId,
    activeFarmId,
    pronta
  );
  const egua = eguas.find((e) => e.id === f.receptora);
  const nomeDaEgua = egua?.nome || egua?.brinco || '';
  const total = pronta ? 1 : Number(f.quantos);
  const idade = Number(f.idade);
  const valor = numeroBr(f.valor);
  const escreveFornecedor = f.fornecedor === OUTRO || fornecedores.length === 0;
  const escolheFazenda = !pronta && !activeFarmId && farms.length > 1;
  const regra = f.raca ? regraDaRaca(registros?.regras ?? [], f.raca) : undefined;
  const associacao = regra?.associacao;
  const prazoDoLaudo =
    modo === 'congelado' && f.cobertura && regra?.congelado_meses
      ? somarMesesData(f.cobertura, regra.congelado_meses)
      : null;
  const gestacao = egua ? diasGestacao(egua.raca, 'equino') : null;
  const parto =
    f.transferencia && gestacao && idade ? somarDiasData(f.transferencia, gestacao - idade) : null;

  const erro = (): string | null => {
    const futuro = (dia: string) => !dia || dia > hoje;
    if (!f.doadora.trim()) {
      return 'Informe o nome da doadora.';
    }
    if (!f.raca) {
      return 'Escolha a raça do embrião: é ela que vai para o potro.';
    }
    if (!garanhao.nome.trim()) {
      return 'Informe o garanhão.';
    }
    if (escolheFazenda && !f.fazenda) {
      return 'Escolha a fazenda onde o embrião fica.';
    }
    if (!pronta && futuro(f.coleta)) {
      return 'Confira o dia da coleta: a data não pode ficar vazia nem ser futura.';
    }
    if (pronta && !egua) {
      return 'Escolha a égua que chegou prenhe.';
    }
    if (pronta && futuro(f.transferencia)) {
      return 'Confira o dia da transferência: a data não pode ficar vazia nem ser futura.';
    }
    if (idade < IDADE_MIN || idade > IDADE_MAX) {
      return `Confira a idade do embrião: de ${IDADE_MIN} a ${IDADE_MAX} dias.`;
    }
    if (pronta && (futuro(f.exame) || f.exame < f.transferencia)) {
      return 'Confira o dia em que a prenhez foi confirmada: depois da transferência e não futuro.';
    }
    if (pronta && f.exame < somarDiasData(f.transferencia, DIA_DO_ULTRASSOM - idade)) {
      return 'A prenhez só aparece no ultrassom a partir do 14º dia. Confira a transferência e o exame.';
    }
    if (escreveFornecedor ? !f.fornecedorNome.trim() : !f.fornecedor) {
      return 'Informe de quem comprou.';
    }
    if (futuro(f.compra)) {
      return 'Confira o dia da compra: a data não pode ficar vazia nem ser futura.';
    }
    if (pagamento !== 'sem' && !(valor > 0)) {
      return 'Informe o valor de cada embrião.';
    }
    return pagamento === 'conta' && (!f.vencimento || f.vencimento < f.compra)
      ? 'Confira o vencimento: ele não pode ficar vazio nem ser anterior à compra.'
      : null;
  };

  /** A compra já está gravada: papel que não subir não desfaz nada, só fica pendente em Registros. */
  const guardarPapeis = async (compraId: string) => {
    for (const tipo of ['nota', 'laudo'] as const) {
      const arquivo = papeis[tipo];
      if (!arquivo || !activeTenantId) {
        continue;
      }
      try {
        await guardarDocumentoDaCompra(activeTenantId, compraId, tipo, arquivo);
      } catch {
        toast.error(
          `A compra foi gravada, mas ${tipo === 'nota' ? 'a nota fiscal' : 'o laudo'} não foi enviado. Anexe em Registros.`,
          { duration: 9000 }
        );
      }
    }
  };

  const salvar = async () => {
    const falta = erro();
    if (falta) {
      toast.error(falta);
      return;
    }
    const r = await gravar<{ id: string; codigos: string[]; embrioes: string[] }>(
      'haras_embriao_comprar',
      {
        modo,
        fazenda_id: activeFarmId || f.fazenda || null,
        doadora_nome: f.doadora.trim(),
        doadora_registro: f.registro.trim() || null,
        raca: f.raca,
        garanhao_id: garanhao.id || null,
        garanhao_nome: garanhao.nome.trim(),
        idade_dias: idade,
        ...(pronta
          ? {
              receptora_id: f.receptora,
              transferido_em: f.transferencia,
              prenhez_em: f.exame,
            }
          : {
              embrioes: total,
              coletado_em: f.coleta,
              cobertura_em: f.cobertura || null,
              guardado_em: modo === 'congelado' ? f.guardado.trim() || null : null,
            }),
        comprado_em: f.compra,
        fornecedor_id: escreveFornecedor ? null : f.fornecedor,
        fornecedor_nome: escreveFornecedor ? f.fornecedorNome.trim() : null,
        pagamento,
        valor: pagamento === 'sem' ? null : valor,
        vencimento: pagamento === 'conta' ? f.vencimento : null,
      }
    );
    if (!r) {
      return;
    }
    if (escreveFornecedor) {
      atualizarCadastro(queryClient, 'parceiros');
    }
    toast.success(
      `${total === 1 ? 'Embrião gravado' : 'Embriões gravados'}: ${(r.codigos ?? []).join(', ')}.`
    );
    if (papeis.nota || papeis.laudo) {
      setEnviando(true);
      await guardarPapeis(r.id);
      setEnviando(false);
      reler();
    }
    if (modo === 'fresco' && r.embrioes?.[0]) {
      aoTransferir(r.embrioes[0]);
    } else {
      aoFechar();
    }
  };

  const texto = (
    id: string,
    rotulo: string,
    chave: keyof typeof f,
    extra?: React.InputHTMLAttributes<HTMLInputElement>
  ) => (
    <Campo id={id} rotulo={rotulo}>
      <input
        id={id}
        className="tauze-input"
        autoComplete="off"
        maxLength={120}
        value={f[chave]}
        onChange={(e) => mudar({ [chave]: e.target.value })}
        {...extra}
      />
    </Campo>
  );
  const dia = (id: string, rotulo: string, chave: keyof typeof f, max?: string) => (
    <Campo id={id} rotulo={rotulo}>
      <DateInput
        id={id}
        className="tauze-input"
        value={f[chave]}
        max={max}
        onChange={(e) => mudar({ [chave]: e.target.value })}
      />
    </Campo>
  );
  const numeroDaIdade = (rotulo: string) =>
    texto('compra-idade', rotulo, 'idade', {
      inputMode: 'numeric',
      maxLength: 2,
      onChange: (e) => mudar({ idade: e.target.value.replace(/\D/g, '') }),
    });

  return (
    <SidePanel
      isOpen
      size="medium"
      onClose={aoFechar}
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
      title="Embrião comprado"
      subtitle={
        pronta
          ? 'Para quem comprou a prenhez: a égua já chegou com o embrião.'
          : 'Cada embrião recebe um código e segue o mesmo caminho dos da casa.'
      }
      icon={FlaskConical}
      submitLabel={total === 1 ? 'Gravar embrião' : `Gravar ${total} embriões`}
      loading={salvando || enviando}
    >
      <section className="tauze-form-section haras-campos">
        <Cartoes titulo="Como chegou" valor={modo} opcoes={MODOS} aoMudar={setModo} />
      </section>

      <Secao titulo="Pais">
        <div className="tauze-input-grid grid-col-2">
          {texto('compra-doadora', 'Doadora', 'doadora')}
          {texto('compra-registro', 'Registro da doadora', 'registro', { maxLength: 60 })}
          <Campo id="compra-raca" rotulo="Raça do embrião">
            <select
              id="compra-raca"
              className="tauze-input"
              value={f.raca}
              onChange={(e) => mudar({ raca: e.target.value })}
            >
              <option value="">Escolha</option>
              {[...RACAS_POR_ESPECIE.equino.map((r) => r.raca), SEM_RACA].map((r) => (
                <option key={r}>{r}</option>
              ))}
            </select>
          </Campo>
          <CampoDoGaranhao
            rotulo="Garanhão"
            tipoDaEgua={null}
            garanhoes={acompanhamento?.garanhoes ?? []}
            id={garanhao.id}
            nome={garanhao.nome}
            aoMudar={(id, nome) => setGaranhao({ id, nome })}
          />
        </div>
        <p className="haras-vazio">
          A doadora fica só como mãe de fora na genealogia. Ela não entra no plantel nem conta no
          limite do plano.
          {associacao && ` Sem o registro dela, a ${associacao} não registra o potro.`}
        </p>
      </Secao>

      {pronta ? (
        <Secao titulo="Receptora">
          <div className="tauze-input-grid grid-col-2">
            <Campo id="compra-receptora" rotulo="Égua que chegou prenhe">
              <select
                id="compra-receptora"
                className="tauze-input"
                value={f.receptora}
                onChange={(e) => mudar({ receptora: e.target.value })}
              >
                <option value="">Escolha</option>
                {eguas.map((e) => (
                  <option key={e.id} value={e.id}>
                    {e.nome || e.brinco}
                  </option>
                ))}
              </select>
            </Campo>
            {dia('compra-transferencia', 'Dia da transferência', 'transferencia', hoje)}
            {numeroDaIdade('Idade do embrião, em dias')}
            {dia('compra-exame', 'Prenhez confirmada em', 'exame', hoje)}
          </div>
          <p className="haras-vazio">
            {eguas.length === 0 && !lendoEguas
              ? 'Nenhuma égua livre no plantel. Cadastre primeiro a égua que chegou, em Plantel.'
              : `${parto ? `Parto previsto para ${formatDateBR(parto)}. ${nomeDaEgua} entra em Prenhezes hoje mesmo. ` : ''}A receptora conta no plantel, como as outras.`}
          </p>
        </Secao>
      ) : (
        <Secao titulo="Embrião">
          <div className="tauze-input-grid haras-tres">
            <Campo id="compra-quantos" rotulo="Quantos embriões">
              <select
                id="compra-quantos"
                className="tauze-input"
                value={f.quantos}
                onChange={(e) => mudar({ quantos: e.target.value })}
              >
                {Array.from({ length: MAX_EMBRIOES }, (_, i) => (
                  <option key={i + 1}>{i + 1}</option>
                ))}
              </select>
            </Campo>
            {dia('compra-coleta', 'Dia da coleta', 'coleta', hoje)}
            {numeroDaIdade('Idade, em dias')}
          </div>
          <div className="tauze-input-grid grid-col-2">
            {dia('compra-cobertura', 'Dia da cobertura (opcional)', 'cobertura', f.coleta || hoje)}
            {modo === 'congelado' &&
              texto('compra-guardado', 'Onde está guardado (opcional)', 'guardado')}
            {escolheFazenda && (
              <Campo id="compra-fazenda" rotulo="Fazenda onde fica">
                <select
                  id="compra-fazenda"
                  className="tauze-input"
                  value={f.fazenda}
                  onChange={(e) => mudar({ fazenda: e.target.value })}
                >
                  <option value="">Escolha</option>
                  {farms.map((x) => (
                    <option key={x.id} value={x.id}>
                      {x.name}
                    </option>
                  ))}
                </select>
              </Campo>
            )}
          </div>
          {prazoDoLaudo && (
            <p className="haras-vazio">
              Com o dia da cobertura, o sistema avisa o prazo do laudo: {formatDateBR(prazoDoLaudo)}{' '}
              na {associacao}.
            </p>
          )}
        </Secao>
      )}

      <Secao titulo="Compra">
        <div className="tauze-input-grid grid-col-2">
          <Campo id="compra-fornecedor" rotulo="De quem comprou">
            {fornecedores.length > 0 && (
              <select
                id="compra-fornecedor"
                className="tauze-input"
                value={f.fornecedor}
                onChange={(e) => mudar({ fornecedor: e.target.value })}
              >
                <option value="">Escolha</option>
                {fornecedores.map((x) => (
                  <option key={x.id} value={x.id}>
                    {x.nome}
                  </option>
                ))}
                <option value={OUTRO}>Outro, escrever o nome</option>
              </select>
            )}
            {escreveFornecedor && (
              <input
                id={fornecedores.length > 0 ? undefined : 'compra-fornecedor'}
                aria-label={fornecedores.length > 0 ? 'Nome de quem vendeu' : undefined}
                className="tauze-input"
                placeholder="Nome de quem vendeu"
                maxLength={120}
                value={f.fornecedorNome}
                onChange={(e) => mudar({ fornecedorNome: e.target.value })}
              />
            )}
          </Campo>
          {dia('compra-dia', 'Dia da compra', 'compra', hoje)}
          {pagamento !== 'sem' &&
            texto('compra-valor', `Valor ${pronta ? 'do' : 'de cada'} embrião, em R$`, 'valor', {
              inputMode: 'decimal',
              maxLength: 14,
            })}
          {pagamento === 'conta' && dia('compra-vencimento', 'Vencimento', 'vencimento')}
        </div>
        <Cartoes
          titulo="Pagamento"
          valor={pagamento}
          opcoes={criaConta ? PAGAMENTOS : PAGAMENTOS.slice(1)}
          aoMudar={setPagamento}
        />
        {pagamento !== 'sem' && (
          <p className="haras-vazio">
            {pronta
              ? 'Aqui entra só o valor do embrião. O valor da égua fica no cadastro dela.'
              : `${valor > 0 ? `Total de ${formatCurrency(valor * total)}. ` : ''}O valor de cada embrião vai para o custo do potro que nascer dele.`}
          </p>
        )}
      </Secao>

      {anexa && (
        <Secao titulo="Documentos">
          <div className="tauze-input-grid grid-col-2">
            <Papel
              rotulo="Nota fiscal"
              arquivo={papeis.nota}
              aoMudar={(nota) => setPapeis((p) => ({ ...p, nota }))}
            />
            <Papel
              rotulo={pronta ? 'Laudo da transferência' : 'Laudo da coleta'}
              arquivo={papeis.laudo}
              aoMudar={(laudo) => setPapeis((p) => ({ ...p, laudo }))}
            />
          </div>
          {!(papeis.nota && papeis.laudo) && (
            <p className="haras-vazio">
              Dá para gravar sem eles. O que faltar aparece em Registros, porque a associação pede
              na hora de registrar o potro.
            </p>
          )}
        </Secao>
      )}
    </SidePanel>
  );
};
