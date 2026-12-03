-- Formule sportive à 10 équipes (M15 / M18 4x4). À lancer dans Supabase › SQL Editor (coller › Run). Relançable : ne crée pas de doublon.

-- 10 équipes (M15 / M18 4x4) : 1 poule de 4 + 2 poules de 3 (modèle du tournoi M18 F de La Garde, déc. 2026)
insert into chp_formules (famille, nb_equipes, nom, poules, texte)
select '4x4', 10, '1 poule de 4 + 2 poules de 3', '4, 3, 3',
$t$10 équipes engagées. 1 poule de 4 et 2 poules de 3.

Matchs en 1 set de 25 points.

Composition des poules :

{POULES}

4 rotations de matchs en répartissant bien les rencontres :
Tour 1 : 1 match poule A / 1 match poule B / 1 match poule C
Tour 2 : 2 matchs poule A / 1 match poule B
Tour 3 : 2 matchs poule A / 1 match poule C
Tour 4 : 1 match poule A / 1 match poule B / 1 match poule C

Ne pas perdre de temps entre les rencontres avec de longs échauffements au filet, mais privilégier le jeu.

2EME PHASE

Places 1 à 4 - Poule D : Matchs en 1 set de 25 points
1 - 1er poule A
2 - 1er poule B
3 - 1er poule C
4 - 2ème poule A

Places 5 à 7 - Poule E : Matchs en 1 set de 25 points
1 - 2ème poule B
2 - 2ème poule C
3 - 3ème poule A

Places 8 à 10 - Poule F : Matchs en 1 set de 25 points
1 - 3ème poule B
2 - 3ème poule C
3 - 4ème poule A

4 rotations de matchs en répartissant bien les rencontres :
Tour 1 : 1 match poule D / 1 match poule E / 1 match poule F
Tour 2 : 2 matchs poule D / 1 match poule E
Tour 3 : 2 matchs poule D / 1 match poule F
Tour 4 : 1 match poule D / 1 match poule E / 1 match poule F$t$
where not exists (select 1 from chp_formules where famille = '4x4' and nb_equipes = 10);
