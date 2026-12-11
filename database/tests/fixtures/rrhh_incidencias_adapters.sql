-- Adaptador de observación financiera en esquema aislado: no genera egresos.
CREATE FUNCTION sgi_asesores_privado.observar_liquidacion(bigint,date,bigint,text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF $1 IS NOT NULL THEN UPDATE sgi_asesores_privado.liquidaciones SET estado='OBSERVADA' WHERE id_asesor=$1 AND $2 BETWEEN periodo AND hasta AND estado IN ('REVISADA','APROBADA'); END IF; END $$;
