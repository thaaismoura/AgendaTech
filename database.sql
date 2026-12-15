
-- AgendaTech V3.0
-- Desenvolvido por Thais Cristina de Almeida Moura
-- Banco de dados Supabase - Calendario 2027

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

CREATE SCHEMA IF NOT EXISTS pcpi;

REVOKE ALL ON SCHEMA pcpi FROM PUBLIC, anon, authenticated;

CREATE TABLE pcpi.users (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    cpf text UNIQUE NOT NULL,
    name text NOT NULL,
    email text,
    phone text,
    password text NOT NULL,
    role text NOT NULL DEFAULT 'PROFESSOR'
        CHECK (role IN ('PROFESSOR', 'ADMIN')),
    temporary boolean NOT NULL DEFAULT true,
    created_at timestamptz DEFAULT now()
);

CREATE TABLE pcpi.sessions (
    token text PRIMARY KEY,
    uid uuid REFERENCES pcpi.users ON DELETE CASCADE,
    expires timestamptz NOT NULL
);

CREATE TABLE pcpi.settings (
    id boolean PRIMARY KEY DEFAULT true CHECK (id),
    invite_hash text NOT NULL
);

CREATE TABLE pcpi.equipment (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text UNIQUE NOT NULL,
    active boolean NOT NULL DEFAULT true
);

CREATE TABLE pcpi.slots (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    uid uuid REFERENCES pcpi.users,
    equipment_id bigint NOT NULL REFERENCES pcpi.equipment,
    day date NOT NULL
        CHECK (day BETWEEN '2027-01-01' AND '2027-12-31'),
    lesson int NOT NULL CHECK (lesson BETWEEN 1 AND 6),
    subject text,
    classroom text,
    status text NOT NULL CHECK (
        status IN (
            'CONFIRMADA',
            'CANCELADA',
            'CONCLUIDA',
            'MANUTENCAO'
        )
    ),
    term text,
    accepted_at timestamptz,
    created_at timestamptz DEFAULT now()
);

CREATE UNIQUE INDEX exclusive_slot
ON pcpi.slots (equipment_id, day, lesson)
WHERE status <> 'CANCELADA';

CREATE TABLE pcpi.audit (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    actor uuid,
    action text,
    detail jsonb,
    at timestamptz DEFAULT now()
);

CREATE TABLE pcpi.attempts (
    cpf text PRIMARY KEY,
    count int NOT NULL,
    since timestamptz NOT NULL
);

INSERT INTO pcpi.equipment (name) VALUES
    ('Projetor 01'),
    ('Projetor 02'),
    ('Projetor 03'),
    ('Projetor 04'),
    ('Datashow 01'),
    ('Datashow 02'),
    ('Caixa de som 01'),
    ('Extensao 01'),
    ('Extensao 02'),
    ('Sala de Tecnologia'),
    ('Laboratório de Ciências');

REVOKE ALL ON ALL TABLES IN SCHEMA pcpi
FROM PUBLIC, anon, authenticated;

REVOKE ALL ON ALL SEQUENCES IN SCHEMA pcpi
FROM PUBLIC, anon, authenticated;

CREATE FUNCTION pcpi.valid_cpf(c text)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    s int;
    d int;
    i int;
    j int;
BEGIN
    IF c IS NULL
       OR c !~ '^[0-9]{11}$'
       OR c = repeat(left(c, 1), 11)
    THEN
        RETURN false;
    END IF;

    FOR j IN 9..10 LOOP
        s := 0;

        FOR i IN 1..j LOOP
            s := s + substring(c, i, 1)::int * (j + 2 - i);
        END LOOP;

        d := (s * 10) % 11;

        IF d = 10 THEN
            d := 0;
        END IF;

        IF d <> substring(c, j + 1, 1)::int THEN
            RETURN false;
        END IF;
    END LOOP;

    RETURN true;
END;
$$;

CREATE FUNCTION public.pcpi_api(
    action text,
    payload jsonb DEFAULT '{}',
    session_token text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pcpi, extensions
AS $$
DECLARE
    u pcpi.users%ROWTYPE;
    c text;
    p text;
    t text;
    a boolean;
    n int;
    sid bigint;
    eid bigint;
    dy date;
    ls int;
    st text;
    result jsonb;

    term_text CONSTANT text :=
        'Declaro estar ciente de que, ao retirar o equipamento na Sala de Planejamento ou utilizar o espaço reservado, assumo a responsabilidade por sua guarda, conservação e utilização adequada, comprometendo-me a devolver o equipamento ou entregar o espaço em boas condições após o uso.';

BEGIN

    c := regexp_replace(
        coalesce(payload->>'cpf', ''),
        '[^0-9]',
        '',
        'g'
    );

    -- Cadastro de professores

    IF action = 'register' THEN

        IF NOT EXISTS (
            SELECT 1
            FROM pcpi.settings
            WHERE invite_hash = encode(
                digest(
                    coalesce(payload->>'invite', ''),
                    'sha256'
                ),
                'hex'
            )
        ) THEN
            RETURN jsonb_build_object(
                'error',
                'Código de cadastro inválido.'
            );
        END IF;

        IF NOT pcpi.valid_cpf(c)
           OR length(
               trim(coalesce(payload->>'name', ''))
           ) NOT BETWEEN 3 AND 120
        THEN
            RETURN jsonb_build_object(
                'error',
                'Nome ou CPF inválido.'
            );
        END IF;

        p := encode(gen_random_bytes(12), 'hex');

        INSERT INTO pcpi.users (
            cpf,
            name,
            email,
            phone,
            password
        )
        VALUES (
            c,
            trim(payload->>'name'),
            left(payload->>'email', 200),
            left(payload->>'phone', 40),
            crypt(p, gen_salt('bf', 12))
        );

        RETURN jsonb_build_object(
            'temporary_password',
            p
        );

    -- Login

    ELSIF action = 'login' THEN

        IF length(c) <> 11 THEN
            RETURN jsonb_build_object(
                'error',
                'Credenciais inválidas.'
            );
        END IF;

        INSERT INTO pcpi.attempts
        VALUES (c, 1, now())

        ON CONFLICT (cpf) DO UPDATE
        SET count = CASE
            WHEN attempts.since < now() - interval '15 minutes'
            THEN 1
            ELSE attempts.count + 1
        END,
        since = CASE
            WHEN attempts.since < now() - interval '15 minutes'
            THEN now()
            ELSE attempts.since
        END

        RETURNING count INTO n;

        IF n > 8 THEN
            RETURN jsonb_build_object(
                'error',
                'Muitas tentativas. Aguarde 15 minutos.'
            );
        END IF;

        SELECT *
        INTO u
        FROM pcpi.users
        WHERE cpf = c;

        IF u.id IS NULL
           OR octet_length(
               coalesce(payload->>'password', '')
           ) > 72
           OR crypt(
               coalesce(payload->>'password', ''),
               u.password
           ) <> u.password
        THEN
            RETURN jsonb_build_object(
                'error',
                'Credenciais inválidas.'
            );
        END IF;

        DELETE FROM pcpi.attempts
        WHERE cpf = c;

        DELETE FROM pcpi.sessions
        WHERE expires < now();

        t := encode(gen_random_bytes(32), 'hex');

        INSERT INTO pcpi.sessions
        VALUES (
            encode(digest(t, 'sha256'), 'hex'),
            u.id,
            now() + interval '8 hours'
        );

        RETURN jsonb_build_object('token', t);

    END IF;

    -- Validacao da sessao

    SELECT users.*
    INTO u
    FROM pcpi.users
    JOIN pcpi.sessions s
        ON s.uid = users.id
    WHERE s.token = encode(
        digest(coalesce(session_token, ''), 'sha256'),
        'hex'
    )
    AND s.expires > now();

    IF u.id IS NULL THEN
        RETURN jsonb_build_object(
            'error',
            'Sessão inválida. Entre novamente.'
        );
    END IF;

    a := u.role = 'ADMIN';

    -- Sair do sistema

    IF action = 'logout' THEN

        DELETE FROM pcpi.sessions
        WHERE token = encode(
            digest(session_token, 'sha256'),
            'hex'
        );

        RETURN '{}'::jsonb;

    END IF;

    -- Dados do usuario

    IF action = 'me' THEN
        RETURN to_jsonb(u) - 'password';
    END IF;

    -- Alteracao de senha

    IF action = 'password' THEN

        p := payload->>'password';

        IF p IS NULL
           OR length(p) < 10
           OR octet_length(p) > 72
           OR crypt(p, u.password) = u.password
        THEN
            RETURN jsonb_build_object(
                'error',
                'Use uma nova senha de pelo menos 10 caracteres e até 72 bytes.'
            );
        END IF;

        UPDATE pcpi.users
        SET password = crypt(p, gen_salt('bf', 12)),
            temporary = false
        WHERE id = u.id;

        DELETE FROM pcpi.sessions
        WHERE uid = u.id
        AND token <> encode(
            digest(session_token, 'sha256'),
            'hex'
        );

        RETURN '{}'::jsonb;

    END IF;

    IF u.temporary THEN
        RETURN jsonb_build_object(
            'error',
            'Altere a senha provisória primeiro.'
        );
    END IF;

    -- Atualizacao do perfil

    IF action = 'profile' THEN

        IF length(
            trim(coalesce(payload->>'name', ''))
        ) NOT BETWEEN 3 AND 120 THEN
            RETURN jsonb_build_object(
                'error',
                'Nome inválido.'
            );
        END IF;

        UPDATE pcpi.users
        SET name = trim(payload->>'name'),
            email = left(payload->>'email', 200),
            phone = left(payload->>'phone', 40)
        WHERE id = u.id;

        RETURN '{}'::jsonb;

    -- Lista de recursos

    ELSIF action = 'equipment' THEN

        RETURN coalesce(
            (
                SELECT jsonb_agg(
                    to_jsonb(e) ORDER BY name
                )
                FROM pcpi.equipment e
                WHERE active OR a
            ),
            '[]'::jsonb
        );

    -- Disponibilidade dos recursos

    ELSIF action = 'availability' THEN

        RETURN coalesce(
            (
                SELECT jsonb_agg(
                    jsonb_build_object(
                        'equipment_id', equipment_id,
                        'day', day,
                        'lesson', lesson
                    )
                )
                FROM pcpi.slots
                WHERE status <> 'CANCELADA'
            ),
            '[]'::jsonb
        );

    -- Consulta de agendamentos

    ELSIF action = 'reservations' THEN

        RETURN coalesce(
            (
                SELECT jsonb_agg(
                    to_jsonb(s) ||
                    jsonb_build_object(
                        'equipment', e.name,
                        'teacher', v.name
                    )
                    ORDER BY day, lesson
                )
                FROM pcpi.slots s
                JOIN pcpi.equipment e
                    ON e.id = s.equipment_id
                LEFT JOIN pcpi.users v
                    ON v.id = s.uid
                WHERE a OR s.uid = u.id
            ),
            '[]'::jsonb
        );

    -- Painel administrativo de professores

    ELSIF action = 'teachers' AND a THEN

        RETURN coalesce(
            (
                SELECT jsonb_agg(
                    to_jsonb(v) - 'password' - 'cpf'
                    ORDER BY name
                )
                FROM pcpi.users v
                WHERE role = 'PROFESSOR'
            ),
            '[]'::jsonb
        );

    -- Redefinicao de senha pelo administrador

    ELSIF action = 'reset' AND a THEN

        p := encode(gen_random_bytes(12), 'hex');

        UPDATE pcpi.users
        SET password = crypt(p, gen_salt('bf', 12)),
            temporary = true
        WHERE id = (payload->>'uid')::uuid
        AND role = 'PROFESSOR';

        IF NOT FOUND THEN
            RETURN jsonb_build_object(
                'error',
                'Professor não encontrado.'
            );
        END IF;

        DELETE FROM pcpi.sessions
        WHERE uid = (payload->>'uid')::uuid;

        INSERT INTO pcpi.audit (
            actor,
            action,
            detail
        )
        VALUES (
            u.id,
            action,
            jsonb_build_object(
                'uid',
                payload->>'uid'
            )
        );

        RETURN jsonb_build_object(
            'temporary_password',
            p
        );

    -- Gerenciamento de equipamentos e salas

    ELSIF action = 'equipment_save' AND a THEN

        IF length(
            trim(coalesce(payload->>'name', ''))
        ) = 0 THEN
            RETURN jsonb_build_object(
                'error',
                'Informe o nome do recurso.'
            );
        END IF;

        IF payload->>'id' IS NULL THEN

            INSERT INTO pcpi.equipment (name)
            VALUES (trim(payload->>'name'));

        ELSE

            UPDATE pcpi.equipment
            SET name = trim(payload->>'name'),
                active = (payload->>'active')::boolean
            WHERE id = (payload->>'id')::bigint;

        END IF;

    -- Agendamento, edicao e manutencao

    ELSIF action IN ('book', 'edit', 'block') THEN

        IF action <> 'book' AND NOT a THEN
            RETURN jsonb_build_object(
                'error',
                'Sem permissão.'
            );
        END IF;

        eid := (payload->>'equipment_id')::bigint;
        dy := (payload->>'day')::date;
        ls := (payload->>'lesson')::int;

        PERFORM 1
        FROM pcpi.equipment
        WHERE id = eid
        AND active
        FOR UPDATE;

        IF NOT FOUND THEN
            RETURN jsonb_build_object(
                'error',
                'Recurso indisponível.'
            );
        END IF;

        -- Aprovacao automatica

        IF action = 'book' THEN

            IF payload->>'accept' IS DISTINCT FROM 'true'
               OR length(
                   trim(coalesce(payload->>'subject', ''))
               ) = 0
               OR length(
                   trim(coalesce(payload->>'classroom', ''))
               ) = 0
            THEN
                RETURN jsonb_build_object(
                    'error',
                    'Preencha os dados e aceite o termo.'
                );
            END IF;

            INSERT INTO pcpi.slots (
                uid,
                equipment_id,
                day,
                lesson,
                subject,
                classroom,
                status,
                term,
                accepted_at
            )
            VALUES (
                u.id,
                eid,
                dy,
                ls,
                left(payload->>'subject', 100),
                left(payload->>'classroom', 60),
                'CONFIRMADA',
                term_text,
                now()
            );

        -- Bloqueio para manutencao

        ELSIF action = 'block' THEN

            INSERT INTO pcpi.slots (
                equipment_id,
                day,
                lesson,
                status
            )
            VALUES (
                eid,
                dy,
                ls,
                'MANUTENCAO'
            );

        -- Edicao administrativa

        ELSE

            UPDATE pcpi.slots
            SET equipment_id = eid,
                day = dy,
                lesson = ls,
                subject = left(payload->>'subject', 100),
                classroom = left(payload->>'classroom', 60)
            WHERE id = (payload->>'id')::bigint
            AND status = 'CONFIRMADA';

            IF NOT FOUND THEN
                RETURN jsonb_build_object(
                    'error',
                    'Reserva não encontrada.'
                );
            END IF;

        END IF;

    -- Cancelamento e conclusao

    ELSIF action = 'status' AND a THEN

        st := payload->>'status';

        IF st IS NULL
           OR st NOT IN ('CANCELADA', 'CONCLUIDA')
        THEN
            RETURN jsonb_build_object(
                'error',
                'Situação inválida.'
            );
        END IF;

        UPDATE pcpi.slots
        SET status = st
        WHERE id = (payload->>'id')::bigint
        AND status IN ('CONFIRMADA', 'MANUTENCAO');

        IF NOT FOUND THEN
            RETURN jsonb_build_object(
                'error',
                'Reserva não encontrada.'
            );
        END IF;

    ELSE

        RETURN jsonb_build_object(
            'error',
            'Ação não permitida.'
        );

    END IF;

    -- Registro de acoes administrativas

    IF a THEN

        INSERT INTO pcpi.audit (
            actor,
            action,
            detail
        )
        VALUES (
            u.id,
            action,
            payload - 'password' - 'invite'
        );

    END IF;

    RETURN '{}'::jsonb;

EXCEPTION

    WHEN unique_violation THEN

        RETURN jsonb_build_object(
            'error',
            'Registro duplicado ou recurso já reservado neste horário.'
        );

    WHEN check_violation
        OR invalid_text_representation
        OR not_null_violation
        OR invalid_datetime_format
        OR datetime_field_overflow
        OR numeric_value_out_of_range
    THEN

        RETURN jsonb_build_object(
            'error',
            'Dados inválidos.'
        );

END;
$$;

REVOKE ALL ON FUNCTION public.pcpi_api(
    text,
    jsonb,
    text
)
FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.pcpi_api(
    text,
    jsonb,
    text
)
TO anon, authenticated;

COMMIT;

-- FIM DO CODIGO AGENDATECH V3.0

BEGIN;

DO $update$
DECLARE
    codigo text;
    original text;
    novo text;

BEGIN

    codigo := pg_get_functiondef(
        'public.pcpi_api(text,jsonb,text)'::regprocedure
    );

    -- NOVAS REGRAS DE CADASTRO

    original := $old$
        p := encode(gen_random_bytes(12), 'hex');

        INSERT INTO pcpi.users (
            cpf,
            name,
            email,
            phone,
            password
        )
        VALUES (
            c,
            trim(payload->>'name'),
            left(payload->>'email', 200),
            left(payload->>'phone', 40),
            crypt(p, gen_salt('bf', 12))
        );

        RETURN jsonb_build_object(
            'temporary_password',
            p
        );
$old$;

    novo := $new$

        IF length(trim(coalesce(payload->>'email', ''))) > 200
           OR trim(coalesce(payload->>'email', ''))
              !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
        THEN
            RETURN jsonb_build_object(
                'error',
                'Informe um e-mail válido. O e-mail é obrigatório.'
            );
        END IF;

        p := coalesce(payload->>'password', '');

        IF length(p) <> 8
           OR p !~ '[A-Z]'
           OR p !~ '[a-z]'
           OR p !~ '[0-9]'
           OR p !~ '[[:punct:]]'
           OR p ~ '[[:space:]]'
        THEN
            RETURN jsonb_build_object(
                'error',
                'A senha deve ter exatamente 8 caracteres, incluindo maiúscula, minúscula, número e caractere especial, sem espaços.'
            );
        END IF;

        INSERT INTO pcpi.users (
            cpf,
            name,
            email,
            phone,
            password,
            temporary,
            role
        )
        VALUES (
            c,
            trim(payload->>'name'),
            lower(trim(payload->>'email')),
            left(payload->>'phone', 40),
            crypt(p, gen_salt('bf', 12)),
            false,
            'PROFESSOR'
        );

        RETURN jsonb_build_object(
            'success', true,
            'message', 'Cadastro realizado com sucesso!'
        );

$new$;

    IF position(original in codigo) = 0 THEN
        RAISE EXCEPTION
            'Trecho original de cadastro não encontrado. Atualização cancelada.';
    END IF;

    codigo := replace(codigo, original, novo);

    -- NOVAS REGRAS PARA ALTERACAO DE SENHA

    original := $old$
        IF p IS NULL
           OR length(p) < 10
           OR octet_length(p) > 72
           OR crypt(p, u.password) = u.password
        THEN
            RETURN jsonb_build_object(
                'error',
                'Use uma nova senha de pelo menos 10 caracteres e até 72 bytes.'
            );
        END IF;
$old$;

    novo := $new$
        IF p IS NULL
           OR length(p) <> 8
           OR p !~ '[A-Z]'
           OR p !~ '[a-z]'
           OR p !~ '[0-9]'
           OR p !~ '[[:punct:]]'
           OR p ~ '[[:space:]]'
           OR crypt(p, u.password) = u.password
        THEN
            RETURN jsonb_build_object(
                'error',
                'Escolha uma nova senha de 8 caracteres com maiúscula, minúscula, número e caractere especial, sem espaços.'
            );
        END IF;
$new$;

    IF position(original in codigo) = 0 THEN
        RAISE EXCEPTION
            'Trecho original de senha não encontrado. Atualização cancelada.';
    END IF;

    codigo := replace(codigo, original, novo);

    -- E-MAIL OBRIGATORIO TAMBEM NO PERFIL

    original := $old$
        UPDATE pcpi.users
        SET name = trim(payload->>'name'),
            email = left(payload->>'email', 200),
            phone = left(payload->>'phone', 40)
        WHERE id = u.id;
$old$;

    novo := $new$

        IF length(trim(coalesce(payload->>'email', ''))) > 200
           OR trim(coalesce(payload->>'email', ''))
              !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
        THEN
            RETURN jsonb_build_object(
                'error',
                'Informe um e-mail válido.'
            );
        END IF;

        UPDATE pcpi.users
        SET name = trim(payload->>'name'),
            email = lower(trim(payload->>'email')),
            phone = left(payload->>'phone', 40)
        WHERE id = u.id;

$new$;

    IF position(original in codigo) = 0 THEN
        RAISE EXCEPTION
            'Trecho original do perfil não encontrado. Atualização cancelada.';
    END IF;

    codigo := replace(codigo, original, novo);

    -- APLICA A ATUALIZACAO

    EXECUTE codigo;

END;
$update$;

COMMIT;

SELECT 'AgendaTech atualizado com sucesso!' AS resultado;
