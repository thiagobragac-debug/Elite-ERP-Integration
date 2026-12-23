import React from 'react';
import { Link } from 'react-router-dom';
import { CountdownTimer } from '../../../components/UI/CountdownTimer';
import { campanhaValeParaPlano, precoComDesconto, seloDaCampanha } from '../../../utils/campanha';
import { CTA_TESTE } from '../cta';
import { Icone } from './icones';

interface PricingSectionProps {
  plans: any[];
  activeCampaign: any;
  loadingPlans: boolean;
}

const Limite: React.FC<{ icone: string; children: React.ReactNode }> = ({ icone, children }) => (
  <li>
    <span className="v2-plano-limite-icone">
      <Icone nome={icone} tamanho={16} espessura={2} />
    </span>
    <span>{children}</span>
  </li>
);

const Marcado: React.FC<{ children: React.ReactNode }> = ({ children }) => (
  <li>
    <span className="v2-plano-certo">
      <Icone nome="certo" tamanho={14} espessura={3} />
    </span>
    <span>{children}</span>
  </li>
);

/** Mesmos dados e regras da tabela de planos atual (planos do banco, campanha, destaque do cadastro). */
export const PricingSection: React.FC<PricingSectionProps> = ({
  plans,
  activeCampaign,
  loadingPlans,
}) => (
  <section id="planos" className="v2-secao">
    <div className="v2-largura v2-planos-largura">
      <div className="v2-cabecalho">
        <h2>Planos flexíveis para a escala do seu negócio</h2>
        <p>
          Escolha a oferta comercial ideal para o tamanho da sua fazenda e integre toda a sua
          operação.
        </p>
        {activeCampaign && (
          <div className="v2-campanha">
            <span className="v2-campanha-icone">
              <Icone nome="etiqueta" tamanho={20} />
            </span>
            <div>
              <strong>{activeCampaign.name}</strong>
              <span>{seloDaCampanha(activeCampaign)}</span>
            </div>
            <i aria-hidden="true" />
            <CountdownTimer targetDate={activeCampaign.end_date} />
          </div>
        )}
      </div>

      {loadingPlans ? (
        <p className="v2-planos-carregando">Carregando ofertas comerciais...</p>
      ) : (
        <>
          <div className="v2-teste">
            <div className="v2-teste-texto">
              <h3>Teste grátis por 14 dias</h3>
              <p className="v2-teste-sub">Teste todas as funcionalidades</p>
              <p>
                Não tem certeza de qual plano escolher? Teste a plataforma por 14 dias gratuitamente
                e decida depois.
              </p>
            </div>
            <ul className="v2-plano-lista">
              <Marcado>Todos os módulos liberados</Marcado>
              <Marcado>Depois dos 14 dias, acesso somente leitura até contratar um plano</Marcado>
              <Marcado>Sem cartão de crédito</Marcado>
            </ul>
            <Link to="/cadastro" className="btn-primary v2-cta-grande">
              {CTA_TESTE}
            </Link>
          </div>

          <div className="v2-planos">
            {plans.length === 0 && (
              <div className="v2-plano">
                <h3>Planos sob consulta</h3>
                <p className="v2-plano-nota-vazia">
                  Não foi possível carregar a tabela de preços agora. Comece pelo teste gratuito ou
                  fale com a nossa equipe.
                </p>
                <a href="#lead-contact-form" className="btn-ghost v2-plano-botao">
                  FALAR COM ESPECIALISTA
                </a>
              </div>
            )}

            {plans.map((plan: any, idx: number) => {
              const comCampanha = campanhaValeParaPlano(activeCampaign, plan.id);
              return (
                <article
                  key={plan.id || idx}
                  className={`v2-plano${plan.isPopular ? ' popular' : ''}`}
                >
                  {plan.isPopular && (
                    <span className="v2-plano-selo">Mais popular (recomendado)</span>
                  )}
                  <h3>{plan.name}</h3>
                  <div className="v2-plano-preco">
                    {comCampanha && plan.price > 0 && (
                      <s>De R$ {plan.price.toLocaleString('pt-BR')}</s>
                    )}
                    <div>
                      <strong className={comCampanha ? 'promo' : ''}>
                        {plan.price === 0
                          ? 'Grátis'
                          : comCampanha
                            ? `R$ ${precoComDesconto(plan.price, activeCampaign).toLocaleString('pt-BR', { minimumFractionDigits: 2 })}`
                            : `R$ ${plan.price.toLocaleString('pt-BR')}`}
                      </strong>
                      {plan.price !== 0 && <span>/mês</span>}
                    </div>
                  </div>

                  <ul className="v2-plano-limites">
                    {plan.usersLimit && (
                      <Limite icone="usuarios">
                        Até{' '}
                        <strong>
                          {plan.usersLimit === 999 ? 'Ilimitados' : `${plan.usersLimit} usuários`}
                        </strong>
                      </Limite>
                    )}
                    {plan.farmsLimit && (
                      <Limite icone="casa">
                        <strong>
                          {plan.farmsLimit} {plan.farmsLimit === 1 ? 'fazenda' : 'fazendas'}
                        </strong>
                      </Limite>
                    )}
                    {plan.animalsLimit && (
                      <Limite icone="boi">
                        Até{' '}
                        <strong>
                          {plan.animalsLimit === 99999
                            ? 'Ilimitados'
                            : `${plan.animalsLimit.toLocaleString('pt-BR')} cabeças`}
                        </strong>
                      </Limite>
                    )}
                    {plan.storageLimit && (
                      <Limite icone="disco">
                        Base de <strong>{plan.storageLimit} GB</strong> armazenamento
                      </Limite>
                    )}
                  </ul>

                  <ul className="v2-plano-lista">
                    {plan.features.map((feat: string) => (
                      <Marcado key={feat}>{feat}</Marcado>
                    ))}
                  </ul>

                  <Link
                    to={`/cadastro?plan=${encodeURIComponent(plan.id)}`}
                    className={`${plan.isPopular ? 'btn-primary' : 'btn-ghost'} v2-plano-botao`}
                  >
                    {CTA_TESTE}
                  </Link>
                  <p className="v2-plano-rodape">14 dias de teste grátis antes de assinar</p>
                </article>
              );
            })}
          </div>
        </>
      )}
    </div>
  </section>
);
