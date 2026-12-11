-- Formule sportive à 6 équipes, OPEN et M15 / M18 4x4 (demande du 11/12/2026). À lancer dans Supabase › SQL Editor (coller › Run).
-- Relançable : ne crée pas de doublon. Modifiable ensuite dans Gestion sportive › Formules sportives.
insert into chp_formules (famille, nb_equipes, nom, poules, texte)
select 'open', 6, '2 poules de 3', '3, 3',
$t$6 équipes engagées. 2 poules de 3. Matchs en 1 set de 25 points.

Composition des poules : (1 poule par terrain).

{POULES}

3 rotations de matchs. Ne pas perdre de temps entre les rencontres avec de longs échauffements au filet, mais privilégier le jeu.

2EME PHASE

Places 1 à 4 : Matchs en 2 sets gagnants de 15 points. Tie-break en 11 points. Sur 2 terrains en simultané.
1 - 1er poule A / 2ème poule B
2 - 1er poule B / 2ème poule A
3 - Perdant 1 / Perdant 2
4 - Vainqueur 1 / Vainqueur 2

Places 5 à 6 : Matchs en 3 sets de 25 points (on joue les 3 sets). Sur le 3ème terrain.
1 - 3ème poule A / 3ème poule B

2 rotations de matchs.$t$
where not exists (select 1 from chp_formules where famille = 'open' and nb_equipes = 6);

-- Même formule pour les M15 / M18 4x4
insert into chp_formules (famille, nb_equipes, nom, poules, texte)
select '4x4', 6, '2 poules de 3', '3, 3',
$t$6 équipes engagées. 2 poules de 3. Matchs en 1 set de 25 points.

Composition des poules : (1 poule par terrain).

{POULES}

3 rotations de matchs. Ne pas perdre de temps entre les rencontres avec de longs échauffements au filet, mais privilégier le jeu.

2EME PHASE

Places 1 à 4 : Matchs en 2 sets gagnants de 15 points. Tie-break en 11 points. Sur 2 terrains en simultané.
1 - 1er poule A / 2ème poule B
2 - 1er poule B / 2ème poule A
3 - Perdant 1 / Perdant 2
4 - Vainqueur 1 / Vainqueur 2

Places 5 à 6 : Matchs en 3 sets de 25 points (on joue les 3 sets). Sur le 3ème terrain.
1 - 3ème poule A / 3ème poule B

2 rotations de matchs.$t$
where not exists (select 1 from chp_formules where famille = '4x4' and nb_equipes = 6);
