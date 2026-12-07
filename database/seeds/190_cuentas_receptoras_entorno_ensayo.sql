-- Carga manual de ensayo autorizada para SIGI-MONOLITHE.
-- No es una migración ni se ejecuta automáticamente.
-- Solo utilizar mientras la base y el despliegue estén destinados a pruebas.
-- Los identificadores son sintéticos: NO efectuar transferencias.
-- Antes de ejecutar en una sesión explícitamente autorizada:
-- SET sgi.test_fixture_mode = 'on';
-- SET sgi.test_fixture_project = 'cjwnnroqjltoaqzpxlmh';
BEGIN;
DO $fixture$
DECLARE actor bigint; moneda integer; n integer;
BEGIN
 IF current_setting('sgi.test_fixture_mode',true) IS DISTINCT FROM 'on'
 OR current_setting('sgi.test_fixture_project',true) IS DISTINCT FROM 'cjwnnroqjltoaqzpxlmh'
 THEN RAISE EXCEPTION 'Carga de ensayo no autorizada en esta sesion.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('SIGI_FIXTURE_CUENTAS_190',0));
 SELECT id_usuario INTO actor FROM public.seg_usuarios
 WHERE public.fn_fin_gerencia_configura_cuentas_v1(id_usuario) ORDER BY id_usuario LIMIT 1;
 IF actor IS NULL THEN RAISE EXCEPTION 'No hay referencia de Gerencia autorizada.'; END IF;
 SELECT id_moneda INTO STRICT moneda FROM public.cfg_monedas WHERE codigo='PEN' AND activo;
 SELECT count(*) INTO n FROM public.cfg_tipos_cuenta_financiera WHERE codigo IN ('BANCO','BILLETERA_DIGITAL') AND activo;
 IF n<>2 THEN RAISE EXCEPTION 'Catalogo de tipos incompleto.'; END IF;
 IF EXISTS(SELECT 1 FROM public.fin_cuentas_financieras c WHERE
  regexp_replace(coalesce(c.numero_cuenta,''),'[[:space:]-]','','g') IN ('000000000001','000000000002','000000000003','000000000004','900000000')
  AND c.codigo NOT IN ('FIXTURE-BCP-PEN','FIXTURE-INTERBANK-PEN','FIXTURE-BBVA-PEN','FIXTURE-NACION-PEN','FIXTURE-YAPE-PLIN-PEN'))
 THEN RAISE EXCEPTION 'Colision con una cuenta existente.'; END IF;
 IF EXISTS(SELECT 1 FROM public.fin_cuentas_financieras c WHERE
  c.codigo IN ('FIXTURE-BCP-PEN','FIXTURE-INTERBANK-PEN','FIXTURE-BBVA-PEN','FIXTURE-NACION-PEN','FIXTURE-YAPE-PLIN-PEN')
  AND coalesce(c.observaciones,'') NOT LIKE 'FIXTURE ENSAYO 190:%')
 THEN RAISE EXCEPTION 'Codigo existente no pertenece a esta semilla.'; END IF;
 WITH fixtures(codigo,nombre,entidad,tipo,numero) AS (VALUES
  ('FIXTURE-BCP-PEN','BCP - Cobranzas','BCP','BANCO','000000000001'),
  ('FIXTURE-INTERBANK-PEN','Interbank - Cobranzas','Interbank','BANCO','000000000002'),
  ('FIXTURE-BBVA-PEN','BBVA - Cobranzas','BBVA','BANCO','000000000003'),
  ('FIXTURE-NACION-PEN','Banco de la Nación - Cobranzas','Banco de la Nación','BANCO','000000000004'),
  ('FIXTURE-YAPE-PLIN-PEN','Yape / Plin - Cobranzas','Yape / Plin','BILLETERA_DIGITAL','900000000')
 ), creadas AS (
 INSERT INTO public.fin_cuentas_financieras(id_tipo_cuenta_financiera,id_moneda,codigo,nombre,entidad_financiera,numero_cuenta,cci,titular,permite_ingresos,permite_egresos,observaciones,activo,id_usuario_registro)
 SELECT t.id_tipo_cuenta_financiera,moneda,f.codigo,f.nombre,f.entidad,f.numero,NULL,'Jorge Perez-Acuña Medina',true,false,
 'FIXTURE ENSAYO 190: carga administrativa SQL autorizada para pruebas; no cuenta bancaria verificada. No transferir. Actor de auditoría: referencia técnica de Gerencia, no acción individual.',
 true,actor
 FROM fixtures f JOIN public.cfg_tipos_cuenta_financiera t ON t.codigo=f.tipo AND t.activo
 ON CONFLICT(codigo) DO NOTHING RETURNING id_cuenta_financiera,codigo,id_tipo_cuenta_financiera,numero_cuenta
 )
 INSERT INTO public.fin_cuentas_receptoras_auditoria_v1(id_cuenta_financiera,id_actor,accion,codigo_cuenta,tipo_cuenta,moneda,ultimos_cuatro)
 SELECT c.id_cuenta_financiera,actor,'CREACION_CUENTA',c.codigo,t.codigo,'PEN',right(c.numero_cuenta,4)
 FROM creadas c JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera);
END $fixture$;
COMMIT;
