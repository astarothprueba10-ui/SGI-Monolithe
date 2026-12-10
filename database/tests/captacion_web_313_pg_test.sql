\set ON_ERROR_STOP on
\ir fixtures/captacion_web_313_fixture.sql
\ir ../migrations/313_captacion_web_preliminar_v1.sql
\ir ../migrations/314_captacion_referencia_generada_v1.sql
SET ROLE sigi_cms_user;
SELECT sgi_captacion_privada.registrar_v1('00000000-0000-4000-8000-000000000001','María','987654321',NULL,true,'meta','paid','campaña',NULL,NULL);
SELECT sgi_captacion_privada.registrar_v1('00000000-0000-4000-8000-000000000001','María','987654321',NULL,true,'meta','paid','campaña',NULL,NULL);
SELECT sgi_captacion_privada.registrar_v1('00000000-0000-4000-8000-000000000002','María','987654321',1,true,NULL,NULL,NULL,NULL,NULL);
RESET ROLE;
DO $$
BEGIN
 IF (SELECT count(*) FROM public.crm_prospectos)<>1 OR (SELECT count(*) FROM public.crm_captaciones)<>2 THEN RAISE EXCEPTION 'Captación duplicada'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.sp_listar_prospectos() WHERE nombre_completo='María' AND estado_codigo='NUEVO' AND origen_codigo='WEB' AND telefono='+51987654321' AND id_asesor IS NULL) THEN RAISE EXCEPTION 'Lead no visible en CRM'; END IF;
 IF (SELECT count(*) FROM public.not_notificaciones)<>1 OR NOT EXISTS(SELECT 1 FROM public.not_notificaciones WHERE id_persona=100) THEN RAISE EXCEPTION 'Destinatarios incorrectos'; END IF;
 IF (SELECT count(*) FROM public.crm_prospectos_intereses WHERE id_proyecto=1)<>1 THEN RAISE EXCEPTION 'Proyecto no asociado'; END IF;
 IF has_table_privilege('anon','public.cms_consultas_web','SELECT') OR has_table_privilege('authenticated','public.cms_consultas_web','INSERT') OR has_function_privilege('anon','sgi_captacion_privada.registrar_v1(uuid,text,text,bigint,boolean,text,text,text,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Exposición pública'; END IF;
 BEGIN PERFORM sgi_captacion_privada.registrar_v1(gen_random_uuid(),'María','987654321',2,true,NULL,NULL,NULL,NULL,NULL);RAISE EXCEPTION 'Proyecto oculto admitido'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'LEAD_INVALIDO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM sgi_captacion_privada.registrar_v1(gen_random_uuid(),'Texto'' OR 1=1','987654322',NULL,true,NULL,NULL,NULL,NULL,NULL);RAISE EXCEPTION 'Entrada inválida admitida'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'LEAD_INVALIDO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM sgi_captacion_privada.registrar_v1(gen_random_uuid(),'María','987654322',NULL,false,NULL,NULL,NULL,NULL,NULL);RAISE EXCEPTION 'Consentimiento ausente admitido'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'LEAD_INVALIDO|%' THEN RAISE; END IF; END;
 PERFORM sgi_captacion_privada.registrar_v1(gen_random_uuid(),'María','987654321',NULL,true,NULL,NULL,NULL,NULL,NULL);
 BEGIN PERFORM sgi_captacion_privada.registrar_v1(gen_random_uuid(),'María','987654321',NULL,true,NULL,NULL,NULL,NULL,NULL);RAISE EXCEPTION 'Límite no aplicado'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'LEAD_LIMITE|%' THEN RAISE; END IF; END;
END $$;
-- No vincular por un número de teléfono no verificado a un cliente existente.
INSERT INTO public.core_personas(nombres,apellido_paterno) VALUES('Cliente','Verificado');
INSERT INTO public.core_personas_contactos(id_persona,id_tipo_contacto,valor,principal,verificado,permite_notificaciones)
SELECT id_persona,1,'+51987654322',true,true,true FROM public.core_personas WHERE nombres='Cliente';
SELECT sgi_captacion_privada.registrar_v1(gen_random_uuid(),'Cliente Verificado','987654322',NULL,true,NULL,NULL,NULL,NULL,NULL);
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.crm_prospectos p JOIN public.core_personas pe USING(id_persona) WHERE pe.nombres='Cliente Verificado' AND p.observaciones LIKE '%Posible contacto existente%') THEN RAISE EXCEPTION 'No se mantuvo identidad preliminar independiente'; END IF;
 IF EXISTS(SELECT 1 FROM public.crm_prospectos p JOIN public.core_personas pe USING(id_persona) WHERE pe.nombres='Cliente' AND pe.apellido_paterno='Verificado') THEN RAISE EXCEPTION 'Se vinculó cliente sin verificar identidad'; END IF;
END $$;
