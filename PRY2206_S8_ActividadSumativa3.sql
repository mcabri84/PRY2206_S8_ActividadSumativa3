SET SERVEROUTPUT ON;

--------------------------------------------------------------------------------
-- PRY2206 - Actividad Sumativa S8 - Exp3 (Prueba 3)
-- Entregable: Trigger (Caso 1) + Package/Funciones/Procedimiento (Caso 2)
-- Nota: Ejecutar antes el script base: Script_prueba3_FC.sql (crea y pobla tablas)
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- CASO 1: TRIGGER PARA MANTENER TOTAL_CONSUMOS
--------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER tr_total_consumos_aiud
AFTER INSERT OR UPDATE OR DELETE ON consumo
FOR EACH ROW
BEGIN
  IF INSERTING THEN
    UPDATE total_consumos
       SET monto_consumos = monto_consumos + :NEW.monto
     WHERE id_huesped = :NEW.id_huesped;

    IF SQL%ROWCOUNT = 0 THEN
      INSERT INTO total_consumos (id_huesped, monto_consumos)
      VALUES (:NEW.id_huesped, :NEW.monto);
    END IF;

  ELSIF UPDATING THEN
    IF :NEW.id_huesped = :OLD.id_huesped THEN
      UPDATE total_consumos
         SET monto_consumos = monto_consumos - :OLD.monto + :NEW.monto
       WHERE id_huesped = :NEW.id_huesped;
    ELSE
      UPDATE total_consumos
         SET monto_consumos = monto_consumos - :OLD.monto
       WHERE id_huesped = :OLD.id_huesped;

      UPDATE total_consumos
         SET monto_consumos = monto_consumos + :NEW.monto
       WHERE id_huesped = :NEW.id_huesped;

      IF SQL%ROWCOUNT = 0 THEN
        INSERT INTO total_consumos (id_huesped, monto_consumos)
        VALUES (:NEW.id_huesped, :NEW.monto);
      END IF;
    END IF;

  ELSIF DELETING THEN
    UPDATE total_consumos
       SET monto_consumos = monto_consumos - :OLD.monto
     WHERE id_huesped = :OLD.id_huesped;
  END IF;
END;
/
--------------------------------------------------------------------------------
-- PRUEBA CASO 1 (INSERT/DELETE/UPDATE)
--------------------------------------------------------------------------------
DECLARE
  v_new_id NUMBER;
BEGIN
  SELECT NVL(MAX(id_consumo),0) + 1 INTO v_new_id FROM consumo;

  INSERT INTO consumo (id_consumo, id_reserva, id_huesped, monto)
  VALUES (v_new_id, 1587, 340006, 150);

  DELETE FROM consumo
  WHERE id_consumo = 11473;

  UPDATE consumo
  SET monto = 95
  WHERE id_consumo = 10688;

  COMMIT;
END;
/
-- Validacion esperada:
-- 340004=95, 340006=428, 340008=189
SELECT id_huesped, monto_consumos
FROM total_consumos
WHERE id_huesped IN (340004, 340006, 340008)
ORDER BY id_huesped;
--------------------------------------------------------------------------------
-- RESTAURAR DATA CASO 1 (dejar base como original)
--------------------------------------------------------------------------------
DELETE FROM consumo
WHERE id_reserva = 1587
  AND id_huesped = 340006
  AND monto = 150;

INSERT INTO consumo (id_consumo, id_reserva, id_huesped, monto)
VALUES (11473, 1583, 340004, 63);

UPDATE consumo
SET monto = 117
WHERE id_consumo = 10688;

COMMIT;

-- Validacion esperada:
-- 340004=158, 340006=278, 340008=211
SELECT id_huesped, monto_consumos
FROM total_consumos
WHERE id_huesped IN (340004, 340006, 340008)
ORDER BY id_huesped;

--------------------------------------------------------------------------------
-- CASO 2: PACKAGE + FUNCIONES + PROCEDIMIENTO PRINCIPAL
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- PACKAGE: MONTO TOURS (USD). RETORNA 0 SI NO HAY TOURS
--------------------------------------------------------------------------------
CREATE OR REPLACE PACKAGE pkg_tours IS
  v_monto_tours NUMBER;
  FUNCTION fn_monto_tours(p_id_huesped NUMBER) RETURN NUMBER;
END pkg_tours;
/

CREATE OR REPLACE PACKAGE BODY pkg_tours IS
  FUNCTION fn_monto_tours(p_id_huesped NUMBER) RETURN NUMBER IS
    v_total NUMBER;
  BEGIN
    SELECT NVL(SUM(t.valor_tour * ht.num_personas), 0)
      INTO v_total
      FROM huesped_tour ht
      JOIN tour t ON t.id_tour = ht.id_tour
     WHERE ht.id_huesped = p_id_huesped;

    v_monto_tours := v_total;
    RETURN v_total;
  END fn_monto_tours;
END pkg_tours;
/

--------------------------------------------------------------------------------
-- FUNCION: OBTENER AGENCIA. SI FALLA, REGISTRA EN REG_ERRORES Y RETORNA TEXTO
--------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_obt_agencia(p_id_huesped NUMBER)
RETURN VARCHAR2
IS
  v_nom_agencia agencia.nom_agencia%TYPE;
  v_msg_error   reg_errores.msg_error%TYPE;
BEGIN
  SELECT a.nom_agencia
    INTO v_nom_agencia
    FROM huesped h
    JOIN agencia a ON a.id_agencia = h.id_agencia
   WHERE h.id_huesped = p_id_huesped;

  RETURN v_nom_agencia;

EXCEPTION
  WHEN OTHERS THEN
    v_msg_error := 'ID_HUESPED=' || p_id_huesped || ' - ' || SUBSTR(SQLERRM, 1, 250);

    INSERT INTO reg_errores (id_error, nomsubprograma, msg_error)
    VALUES (sq_error.NEXTVAL, 'FN_OBT_AGENCIA', v_msg_error);

    RETURN 'NO REGISTRA AGENCIA';
END;
/

--------------------------------------------------------------------------------
-- FUNCION: MONTO CONSUMOS (USD) DESDE TOTAL_CONSUMOS
--------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_monto_consumos(p_id_huesped NUMBER)
RETURN NUMBER
IS
  v_monto NUMBER;
BEGIN
  SELECT monto_consumos
    INTO v_monto
    FROM total_consumos
   WHERE id_huesped = p_id_huesped;

  RETURN NVL(v_monto, 0);

EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RETURN 0;
END;
/

--------------------------------------------------------------------------------
-- FUNCION: PORCENTAJE DESCUENTO SEGUN TRAMOS_CONSUMOS
--------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pct_desc_consumos(p_monto_consumos NUMBER)
RETURN NUMBER
IS
  v_pct tramos_consumos.pct%TYPE;
BEGIN
  SELECT pct
    INTO v_pct
    FROM tramos_consumos
   WHERE p_monto_consumos BETWEEN vmin_tramo AND vmax_tramo;

  RETURN NVL(v_pct, 0);

EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RETURN 0;
END;
/

--------------------------------------------------------------------------------
-- FUNCION: CANTIDAD PERSONAS POR RESERVA SEGUN TIPO_HABITACION
-- S=1, D=2, T=3, C=4, SE=2, SP=4
--------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_cant_personas(p_id_reserva NUMBER)
RETURN NUMBER
IS
  v_total NUMBER;
BEGIN
  SELECT NVL(SUM(
           CASE h.tipo_habitacion
             WHEN 'S'  THEN 1
             WHEN 'D'  THEN 2
             WHEN 'T'  THEN 3
             WHEN 'C'  THEN 4
             WHEN 'SE' THEN 2
             WHEN 'SP' THEN 4
             ELSE 1
           END
         ), 0)
    INTO v_total
    FROM detalle_reserva dr
    JOIN habitacion h ON h.id_habitacion = dr.id_habitacion
   WHERE dr.id_reserva = p_id_reserva;

  RETURN v_total;

EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RETURN 0;
END;
/

--------------------------------------------------------------------------------
-- FUNCION: MONTO ALOJAMIENTO (USD) = SUM((valor_habitacion + valor_minibar) * estadia)
--------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_monto_alojamiento(p_id_reserva NUMBER)
RETURN NUMBER
IS
  v_total NUMBER;
BEGIN
  SELECT NVL(SUM((h.valor_habitacion + h.valor_minibar) * r.estadia), 0)
    INTO v_total
    FROM reserva r
    JOIN detalle_reserva dr ON dr.id_reserva = r.id_reserva
    JOIN habitacion h ON h.id_habitacion = dr.id_habitacion
   WHERE r.id_reserva = p_id_reserva;

  RETURN v_total;

EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RETURN 0;
END;
/

--------------------------------------------------------------------------------
-- PROCEDIMIENTO PRINCIPAL: GENERA DETALLE_DIARIO_HUESPEDES PARA FECHA PARAMETRO
-- Reglas principales:
-- - Tours, consumos y alojamiento en USD
-- - Cargo instalaciones: 35000 CLP por persona (se convierte a USD para sumar y luego a CLP)
-- - Desc consumos segun tramos_consumos
-- - Desc agencia: 12% sobre (aloj + consumos + cargo_personas) si agencia = VIAJES ALBERTI
-- - Se inserta en CLP (ROUND a enteros)
--------------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_proceso_diario_huespedes(
  p_fecha_proceso DATE,
  p_tc NUMBER
)
IS
  CURSOR c_salidas IS
    SELECT r.id_reserva,
           r.id_huesped,
           SUBSTR(h.nom_huesped || ' ' || h.appat_huesped || ' ' || h.apmat_huesped, 1, 60) nombre
    FROM reserva r
    JOIN huesped h ON h.id_huesped = r.id_huesped
    WHERE TRUNC(r.ingreso + r.estadia) = TRUNC(p_fecha_proceso);

  v_agencia VARCHAR2(40);

  v_personas NUMBER;
  v_valor_personas_usd NUMBER;

  v_aloj_usd NUMBER;
  v_consumos_usd NUMBER;
  v_tours_usd NUMBER;

  v_pct_desc NUMBER;
  v_desc_consumos_usd NUMBER;

  v_base_agencia_usd NUMBER;
  v_desc_agencia_usd NUMBER;

  v_subtotal_usd NUMBER;
  v_total_usd NUMBER;

  v_msg_error reg_errores.msg_error%TYPE;
BEGIN
  DELETE FROM detalle_diario_huespedes;
  DELETE FROM reg_errores;
  COMMIT;

  FOR r IN c_salidas LOOP
    BEGIN
      v_agencia := fn_obt_agencia(r.id_huesped);

      v_personas := fn_cant_personas(r.id_reserva);
      v_valor_personas_usd := (35000 / p_tc) * v_personas;

      v_aloj_usd := fn_monto_alojamiento(r.id_reserva);
      v_consumos_usd := fn_monto_consumos(r.id_huesped);
      v_tours_usd := pkg_tours.fn_monto_tours(r.id_huesped);

      v_pct_desc := fn_pct_desc_consumos(v_consumos_usd);
      v_desc_consumos_usd := v_consumos_usd * v_pct_desc;

      v_base_agencia_usd := v_aloj_usd + v_consumos_usd + v_valor_personas_usd;

      IF UPPER(v_agencia) = 'VIAJES ALBERTI' THEN
        v_desc_agencia_usd := v_base_agencia_usd * 0.12;
      ELSE
        v_desc_agencia_usd := 0;
      END IF;

      v_subtotal_usd := v_aloj_usd + v_consumos_usd + v_tours_usd + v_valor_personas_usd;
      v_total_usd := v_subtotal_usd - v_desc_consumos_usd - v_desc_agencia_usd;

      INSERT INTO detalle_diario_huespedes
        (id_huesped, nombre, agencia, alojamiento, consumos, tours, subtotal_pago,
         descuento_consumos, descuentos_agencia, total)
      VALUES
        (r.id_huesped,
         r.nombre,
         v_agencia,
         ROUND(v_aloj_usd * p_tc),
         ROUND(v_consumos_usd * p_tc),
         ROUND(v_tours_usd * p_tc),
         ROUND(v_subtotal_usd * p_tc),
         ROUND(v_desc_consumos_usd * p_tc),
         ROUND(v_desc_agencia_usd * p_tc),
         ROUND(v_total_usd * p_tc));

    EXCEPTION
      WHEN OTHERS THEN
        v_msg_error := 'ID_HUESPED=' || r.id_huesped || ' - ' || SUBSTR(SQLERRM, 1, 250);
        INSERT INTO reg_errores (id_error, nomsubprograma, msg_error)
        VALUES (sq_error.NEXTVAL, 'SP_PROCESO_DIARIO_HUESPEDES', v_msg_error);
    END;
  END LOOP;

  COMMIT;
END;
/

--------------------------------------------------------------------------------
-- EJECUCION FINAL SOLICITADA (FECHA Y TIPO CAMBIO)
--------------------------------------------------------------------------------
BEGIN
  sp_proceso_diario_huespedes(TO_DATE('18/08/2021','DD/MM/YYYY'), 915);
END;
/

--------------------------------------------------------------------------------
-- CONSULTAS DE VERIFICACION
--------------------------------------------------------------------------------
SELECT COUNT(*) AS filas
FROM detalle_diario_huespedes;

SELECT *
FROM detalle_diario_huespedes
ORDER BY agencia, id_huesped;

SELECT *
FROM reg_errores
ORDER BY id_error;
