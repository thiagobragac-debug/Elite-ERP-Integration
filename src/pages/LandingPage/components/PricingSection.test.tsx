import { render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { describe, expect, it } from 'vitest';
import { PricingSection } from './PricingSection';

const plano = {
  id: 'p-recria',
  name: 'Plano Recria',
  price: 397,
  usersLimit: 5,
  farmsLimit: 3,
  animalsLimit: 2000,
  storageLimit: 20,
  features: ['Compras', 'Estoque'],
  isPopular: true,
};

const montar = (props: Partial<React.ComponentProps<typeof PricingSection>>) =>
  render(
    <MemoryRouter>
      <PricingSection plans={[]} activeCampaign={null} loadingPlans={false} {...props} />
    </MemoryRouter>
  );

describe('planos da landing', () => {
  it('mostra preço, limites e leva ao cadastro com o plano escolhido', () => {
    montar({ plans: [plano] });
    expect(screen.getByRole('heading', { name: 'Plano Recria' })).toBeInTheDocument();
    expect(screen.getByText('R$ 397')).toBeInTheDocument();
    expect(screen.getByText('2.000 cabeças')).toBeInTheDocument();
    expect(screen.getByText(/Mais popular/)).toBeInTheDocument();
    const links = screen.getAllByRole('link', { name: /Teste grátis de 14 dias/ });
    expect(links.map((l) => l.getAttribute('href'))).toContain('/cadastro?plan=p-recria');
  });

  it('aplica o desconto da campanha só no plano-alvo', () => {
    montar({
      plans: [plano, { ...plano, id: 'p-cria', name: 'Plano Cria', price: 197, isPopular: false }],
      activeCampaign: {
        name: 'Campanha de teste',
        discount_percentage: 20,
        target_plan_ids: ['p-recria'],
        end_date: '2099-01-01T00:00:00Z',
      },
    });
    expect(screen.getByText('R$ 317,60')).toBeInTheDocument();
    expect(screen.getByText('De R$ 397')).toBeInTheDocument();
    expect(screen.getByText('R$ 197')).toBeInTheDocument();
  });

  it('sem planos carregados, oferece o contato com a equipe', () => {
    montar({});
    expect(screen.getByRole('heading', { name: 'Planos sob consulta' })).toBeInTheDocument();
    expect(screen.getByRole('link', { name: 'FALAR COM ESPECIALISTA' })).toHaveAttribute(
      'href',
      '#lead-contact-form'
    );
  });
});
