import React from 'react';
import { campanhaValeParaPlano, precoComDesconto, seloDaCampanha } from '../../utils/campanha';
import { CTA_TESTE } from '../LandingPage/cta';
import { PRIMEIROS_DIAS } from './conteudo';
import type { Campanha, Plano } from './dados';

const reais = (n: number, casas = Number.isInteger(n) ? 0 : 2) =>
  `R$ ${n.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas })}`;

const quantidade = (n: number | null, um: string, varios: string, semLimite: string) =>
  n === null ? semLimite : `${n.toLocaleString('pt-BR')} ${n === 1 ? um : varios}`;

const UmPlano: React.FC<{ plano: Plano; campanha: Campanha | null }> = ({ plano, campanha }) => {
  const desconto = campanha && campanhaValeParaPlano(campanha, plano.id) ? campanha : null;
  return (
    <article className="ini-plano">
      <h3>
        {plano.nome}
        {plano.recomendado && <span className="ini-recomendado">Recomendado</span>}
      </h3>
      <p className="ini-preco">
        {desconto && (
          <s>
            <span className="ini-so-leitor">De </span>
            {reais(plano.preco)}
          </s>
        )}
        <strong>{reais(desconto ? precoComDesconto(plano.preco, desconto) : plano.preco)}</strong>
        <span> por mês</span>
      </p>
      <p className="ini-por-cabeca">
        {plano.cabecas
          ? `${reais(plano.preco / plano.cabecas, 2)} por cabeça, com o plano cheio`
          : 'Valor fixo, sem contar cabeças'}
      </p>
      <ul className="ini-limites">
        <li>{quantidade(plano.cabecas, 'cabeça', 'cabeças', 'Cabeças sem limite')}</li>
        <li>{quantidade(plano.fazendas, 'fazenda', 'fazendas', 'Fazendas sem limite')}</li>
        <li>{quantidade(plano.usuarios, 'usuário', 'usuários', 'Usuários sem limite')}</li>
        {plano.gigabytes && <li>{plano.gigabytes} GB para fotos e documentos</li>}
      </ul>
      <ul className="ini-recursos">
        {plano.recursos.map((r) => (
          <li key={r}>{r}</li>
        ))}
      </ul>
      <a
        href={`/cadastro?plan=${encodeURIComponent(plano.id)}`}
        className={`ini-botao${plano.recomendado ? '' : ' ini-botao-linha'}`}
        aria-label={`${CTA_TESTE}, plano ${plano.nome}`}
      >
        Testar 14 dias
      </a>
    </article>
  );
};

/** undefined = ainda lendo; null = não deu para ler. */
export const Planos: React.FC<{
  planos: Plano[] | null | undefined;
  campanha: Campanha | null;
}> = ({ planos, campanha }) => (
  <section id="planos" className="ini-secao">
    <div className="ini-largura">
      <div className="ini-cabeca">
        <h2>Planos e preços</h2>
        <p>
          O teste de 14 dias abre todos os módulos e não pede cartão. Depois, você escolhe pelo
          tamanho do rebanho. Sem fidelidade.
        </p>
      </div>

      <ol className="ini-dias">
        {PRIMEIROS_DIAS.map(([quando, titulo, texto]) => (
          <li key={quando}>
            <span>{quando}</span>
            <h3>{titulo}</h3>
            <p>{texto}</p>
          </li>
        ))}
      </ol>

      {campanha && planos && planos.length > 0 && (
        <p className="ini-campanha">
          <strong>{campanha.name}</strong> {seloDaCampanha(campanha)}
          {campanha.end_date &&
            `, até ${new Date(campanha.end_date).toLocaleDateString('pt-BR', { timeZone: 'America/Sao_Paulo' })}`}
          .
        </p>
      )}

      {planos && planos.length > 0 ? (
        <div className="ini-planos">
          {planos.map((p) => (
            <UmPlano key={p.id} plano={p} campanha={campanha} />
          ))}
        </div>
      ) : (
        <p className="ini-planos-vazio" role="status">
          {planos === undefined ? (
            'Lendo a tabela de preços.'
          ) : (
            <>
              Não foi possível ler a tabela de preços agora. Você pode{' '}
              <a href="/cadastro">começar o teste</a> ou{' '}
              <a href="#lead-contact-form">pedir os preços pelo formulário</a>.
            </>
          )}
        </p>
      )}

      <dl className="ini-regras">
        <div>
          <dt>Passou do limite de cabeças?</dt>
          <dd>
            Os nascimentos continuam sendo registrados e nada é apagado. Para comprar ou cadastrar
            mais animais, você muda de plano ou contrata um adicional.
          </dd>
        </div>
        <div>
          <dt>Acabou o teste e ainda não decidiu?</dt>
          <dd>Seus dados ficam lá, só para consulta, até você escolher um plano.</dd>
        </div>
        <div>
          <dt>Quer parar?</dt>
          <dd>Cancele pelo próprio sistema. O acesso vale até o fim do período já pago.</dd>
        </div>
      </dl>
    </div>
  </section>
);
