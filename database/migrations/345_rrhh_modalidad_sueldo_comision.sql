-- 345: modalidad mixta explícita; no altera condiciones ni tasas existentes.
BEGIN;
ALTER TABLE sgi_asesores_privado.condiciones_laborales
 DROP CONSTRAINT condiciones_remuneracion_v3,
 ADD CONSTRAINT condiciones_remuneracion_v3 CHECK(
  (esquema IN ('GENERAL','SUELDO_FIJO','SUELDO_COMISION') AND sueldo_mensual>0 AND id_horario IS NOT NULL AND tasa_contado IS NULL AND tasa_financiada IS NULL)
  OR (esquema='PERSONALIZADA' AND sueldo_mensual>0 AND id_horario IS NOT NULL AND tasa_contado IS NOT NULL AND tasa_financiada IS NOT NULL AND tasa_contado BETWEEN 0 AND 100 AND tasa_financiada BETWEEN 0 AND 100)
  OR (esquema='SOLO_COMISION' AND sueldo_mensual=0 AND id_horario IS NULL AND tasa_contado IS NULL AND tasa_financiada IS NULL)
  OR (esquema='HONORARIOS_FIJOS' AND sueldo_mensual>0 AND id_horario IS NULL AND tasa_contado IS NULL AND tasa_financiada IS NULL)
 );
DO $patch$
DECLARE d text; f regprocedure;
BEGIN
 f:='sgi_asesores_privado.insertar_condicion_vinculo_rrhh(bigint,bigint,date,bigint,integer,text,jsonb)'::regprocedure;
 d:=pg_get_functiondef(f);
 IF strpos(d,$a$esquema NOT IN ('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS')$a$)=0 OR strpos(d,$a$OR (esquema='SOLO_COMISION' AND (cargo$a$)=0 THEN RAISE EXCEPTION 'RRHH_345_INSERT_ANCLA'; END IF;
 d:=replace(d,$a$esquema NOT IN ('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS')$a$,$b$esquema NOT IN ('SUELDO_FIJO','SUELDO_COMISION','SOLO_COMISION','HONORARIOS_FIJOS')$b$);
 d:=replace(d,$a$OR (esquema='SOLO_COMISION' AND (cargo$a$,$b$OR (esquema='SUELDO_COMISION' AND (cargo IS DISTINCT FROM 'ASESOR_INMOBILIARIO' OR v IS DISTINCT FROM 'PLANILLA'))
 OR (esquema='SOLO_COMISION' AND (cargo$b$);
 d:=replace(d,$a$esquema='SUELDO_FIJO'$a$,$b$esquema IN ('SUELDO_FIJO','SUELDO_COMISION')$b$);
 d:=replace(d,$a$esquema<>'SUELDO_FIJO'$a$,$b$esquema NOT IN ('SUELDO_FIJO','SUELDO_COMISION')$b$);
 EXECUTE d;
 FOREACH f IN ARRAY ARRAY['sgi_asesores_privado.proteger_condicion_integral()'::regprocedure,'sgi_asesores_privado.proteger_ficha_economica_rrhh()'::regprocedure] LOOP
  d:=pg_get_functiondef(f);
  IF strpos(d,$a$('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS')$a$)=0 THEN RAISE EXCEPTION 'RRHH_345_GUARD_ANCLA'; END IF;
  d:=replace(d,$a$('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS')$a$,$b$('SUELDO_FIJO','SUELDO_COMISION','SOLO_COMISION','HONORARIOS_FIJOS')$b$);
  d:=replace(d,$a$esquema='SOLO_COMISION'$a$,$b$esquema IN ('SOLO_COMISION','SUELDO_COMISION')$b$);
  EXECUTE d;
 END LOOP;
 f:='public.sp_rrhh_transicion_laboral_v1(bigint,bigint,bigint,date,bigint,integer,text,jsonb)'::regprocedure;
 d:=pg_get_functiondef(f);
 IF strpos(d,$a$esquema='SOLO_COMISION' AND asesor IS NULL$a$)=0 THEN RAISE EXCEPTION 'RRHH_345_TRANSICION_ANCLA'; END IF;
 EXECUTE replace(d,$a$esquema='SOLO_COMISION' AND asesor IS NULL$a$,$b$esquema IN ('SOLO_COMISION','SUELDO_COMISION') AND asesor IS NULL$b$);
 f:='public.sp_asesores_tasa_personalizada_v1(bigint,bigint,date,boolean,numeric,numeric,text)'::regprocedure;
 d:=pg_get_functiondef(f);
 IF strpos(d,$a$('SOLO_COMISION','GENERAL','PERSONALIZADA')$a$)=0 THEN RAISE EXCEPTION 'RRHH_345_TASA_ANCLA'; END IF;
 EXECUTE replace(d,$a$('SOLO_COMISION','GENERAL','PERSONALIZADA')$a$,$b$('SOLO_COMISION','SUELDO_COMISION','GENERAL','PERSONALIZADA')$b$);
END $patch$;
COMMIT;
