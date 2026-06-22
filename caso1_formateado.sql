-- solicitud de binds ->
-- que necesidad existe de generar estas selecciones?
-- se puede automatizar un proceso como este de forma de no tener estos binds?

VAR limite_asignacion NUMBER;
EXEC :limite_asignacion := 250000;

VAR fecha_proceso VARCHAR2(6);
EXEC :fecha_proceso := '062021';

DECLARE

   -- cursor 1
	CURSOR profesionales IS
	SELECT pro.*
	  FROM profesional pro
	 ORDER BY cod_profesion ASC,
	          appaterno ASC,
	          nombre ASC;

	profesional           profesionales%rowtype;

   -- variables
	nombre_profesional    VARCHAR2(300);

   -- fecha
	fecha_proceso_as_date DATE := TO_DATE ( '01' || :fecha_proceso );
	mes_proceso           NUMBER := extract(MONTH FROM fecha_proceso_as_date);
	anno_proceso          NUMBER := extract(YEAR FROM fecha_proceso_as_date);

   -- honorarios
	honorarios_sum        NUMBER;
	asesorias_qt          NUMBER;
	numrun_temporal       NUMBER;

   -- datos & calculos
	movilizacion_p        NUMBER;
	asig_movilizacion_v   NUMBER;
	tipo_contrato_p       NUMBER;
	tipo_contrato_nombre  VARCHAR2(200);
	asig_tipo_contrato_v  NUMBER;
	profesion_p           NUMBER;
	profesion_nombre      VARCHAR2(200);
	asig_profesion_v      NUMBER;
	total_asignaciones    NUMBER;
	over_the_limit EXCEPTION;
	PRAGMA exception_init ( over_the_limit,-20998 );

   -- cursor 2
	CURSOR profesiones IS
	SELECT *
	  FROM profesion
	 ORDER BY cod_profesion ASC;

	profesion_c           profesiones%rowtype;

   -- variables
	anno_mes_proceso      NUMBER := TO_NUMBER ( mes_proceso || anno_proceso );
	sum_asesorias         NUMBER;
	sum_honorarios        NUMBER;
	sum_asig_movilizacion NUMBER;
	sum_asig_tcon         NUMBER;
	sum_asig_prof         NUMBER;
	sum_asig_total        NUMBER;

   -- varray
	TYPE unused_porcentajes_type IS
		VARRAY(5) OF NUMBER;
	unused_porcentajes    unused_porcentajes_type := unused_porcentajes_type(
		2,
		4,
		5,
		7,
		9
	);

   -- dml dinamicos
	dml_detalle           VARCHAR2(2000);
	dml_resumen           VARCHAR2(2000);
	dml_errores           VARCHAR2(2000);

   -- en caso de error no manejado
	errores_status        NUMBER := 0;
BEGIN
	dml_detalle := 'INSERT INTO detalle_asignacion_mes '
	               || '(mes_proceso,anno_proceso,run_profesional,nombre_profesional,profesion,nro_asesorias,monto_honorarios,monto_movil_extra,monto_asig_tipocont,monto_asig_profesion,monto_total_asignaciones) '
	               || 'VALUES (:1,:2,:3,:4,:5,:6,:7,:8,:9,:10,:11)';
	dml_resumen := 'INSERT INTO resumen_mes_profesion '
	               || '(anno_mes_proceso, profesion, total_asesorias, monto_total_honorarios, monto_total_movil_extra, monto_total_asig_tipocont, monto_total_asig_prof, monto_total_asignaciones) '
	               || 'VALUES(:1,:2,:3,:4,:5,:6,:7,:8)';
	dml_errores := 'INSERT INTO errores_proceso '
	               || '(error_id, mensaje_error_oracle, mensaje_error_usr) '
	               || 'VALUES(:1,:2,:3)';
	EXECUTE IMMEDIATE 'DROP SEQUENCE sq_error';
	EXECUTE IMMEDIATE 'CREATE SEQUENCE sq_error START WITH 1 INCREMENT BY 1 NOCYCLE NOCACHE';
	EXECUTE IMMEDIATE 'TRUNCATE TABLE detalle_asignacion_mes';
	EXECUTE IMMEDIATE 'TRUNCATE TABLE errores_proceso';
	FOR profesional IN profesionales LOOP
		BEGIN
			nombre_profesional := profesional.nombre
			                      || ' '
			                      || profesional.appaterno;
			SELECT SUM(honorario),
			       COUNT(honorario),
			       numrun_prof
			  INTO
				honorarios_sum,
				asesorias_qt,
				numrun_temporal
			  FROM asesoria
			 WHERE EXTRACT(MONTH FROM inicio_asesoria) = EXTRACT(MONTH FROM fecha_proceso_as_date)
			   AND EXTRACT(YEAR FROM inicio_asesoria) = EXTRACT(YEAR FROM fecha_proceso_as_date)
			   AND numrun_prof = profesional.numrun_prof
			 GROUP BY numrun_prof;

			movilizacion_p := 0;
			CASE
				WHEN profesional.cod_comuna = 82 THEN
					IF honorarios_sum < 350000 THEN
						movilizacion_p := 2;
					END IF;
				WHEN profesional.cod_comuna = 83 THEN
					movilizacion_p := 4;
				WHEN profesional.cod_comuna = 85 THEN
					IF honorarios_sum < 400000 THEN
						movilizacion_p := 5;
					END IF;
				WHEN profesional.cod_comuna = 86 THEN
					IF honorarios_sum < 800000 THEN
						movilizacion_p := 7;
					END IF;
				WHEN profesional.cod_comuna = 89 THEN
					IF honorarios_sum < 680000 THEN
						movilizacion_p := 9;
					END IF;
				ELSE
					movilizacion_p := 0;
			END CASE;

			asig_movilizacion_v := honorarios_sum * ( movilizacion_p / 100 );
			SELECT incentivo,
			       nombre_tpcontrato
			  INTO
				tipo_contrato_p,
				tipo_contrato_nombre
			  FROM tipo_contrato
			 WHERE cod_tpcontrato = profesional.cod_tpcontrato;

			asig_tipo_contrato_v := honorarios_sum * ( tipo_contrato_p / 100 );
			SELECT nombre_profesion
			  INTO profesion_nombre
			  FROM profesion
			 WHERE cod_profesion = profesional.cod_profesion;

			SELECT asignacion
			  INTO profesion_p
			  FROM porcentaje_profesion
			 WHERE cod_profesion = profesional.cod_profesion;

			asig_profesion_v := honorarios_sum * ( profesion_p / 100 );
			total_asignaciones := ROUND(
				asig_movilizacion_v + asig_tipo_contrato_v + asig_profesion_v,
				0
			);
			IF total_asignaciones > :limite_asignacion THEN
				EXECUTE IMMEDIATE dml_detalle
					USING mes_proceso,anno_proceso,
					profesional.numrun_prof,nombre_profesional,profesion_nombre,asesorias_qt,honorarios_sum,asig_movilizacion_v,asig_tipo_contrato_v
					,asig_profesion_v,:limite_asignacion;

				raise_application_error(
					-20998,
					'asignacion supera limite'
				);
			END IF;

			EXECUTE IMMEDIATE dml_detalle
				USING mes_proceso,anno_proceso,
				profesional.numrun_prof,nombre_profesional,profesion_nombre,asesorias_qt,honorarios_sum,asig_movilizacion_v,asig_tipo_contrato_v
				,asig_profesion_v,total_asignaciones;

		EXCEPTION
			WHEN over_the_limit THEN
				EXECUTE IMMEDIATE dml_errores
					USING sq_error.nextval,sqlerrm,'SOBREPASA LIMITE: ' || profesional.numrun_prof;
				CONTINUE;
			WHEN no_data_found THEN
				asig_profesion_v := 0;
				EXECUTE IMMEDIATE dml_errores
					USING sq_error.nextval,sqlerrm,'NO HAY DATA PARA: ' || profesional.numrun_prof;
				CONTINUE;
			WHEN OTHERS THEN
				asig_profesion_v := 0;
				errores_status := 1;
				EXECUTE IMMEDIATE dml_errores
					USING sq_error.nextval,sqlerrm,'ERROR GENERICO PARA: ' || profesional.numrun_prof;
				CONTINUE;
		END;
	END LOOP;

	IF errores_status = 0 THEN
		EXECUTE IMMEDIATE 'TRUNCATE TABLE resumen_mes_profesion';
		FOR profesion_c IN profesiones LOOP
			BEGIN
				SELECT nvl(
					sum(nro_asesorias),
					0
				),
				       nvl(
					       sum(monto_honorarios),
					       0
				       ),
				       nvl(
					       sum(monto_movil_extra),
					       0
				       ),
				       nvl(
					       sum(monto_asig_tipocont),
					       0
				       ),
				       nvl(
					       sum(monto_asig_profesion),
					       0
				       ),
				       nvl(
					       sum(monto_total_asignaciones),
					       0
				       )
				  INTO
					sum_asesorias,
					sum_honorarios,
					sum_asig_movilizacion,
					sum_asig_tcon,
					sum_asig_prof,
					sum_asig_total
				  FROM detalle_asignacion_mes
				 WHERE profesion = profesion_c.nombre_profesion;

				EXECUTE IMMEDIATE dml_resumen
					USING anno_mes_proceso,
					profesion_c.nombre_profesion,sum_asesorias,sum_honorarios,sum_asig_movilizacion,sum_asig_tcon,sum_asig_prof,sum_asig_total
					;

			EXCEPTION
				WHEN OTHERS THEN
					dbms_output.put_line(sqlerrm);
					CONTINUE;
			END;
		END LOOP;

	END IF;

	COMMIT;
END;
/

SELECT *
  FROM detalle_asignacion_mes;
SELECT *
  FROM resumen_mes_profesion;
SELECT *
  FROM errores_proceso;