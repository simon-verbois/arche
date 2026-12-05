# Arche

Client mobile indépendant pour OpenCloud. Arche utilise directement l’instance de chaque compte.

## Aperçu

| Fichiers | Espaces | Choix de la destination | Transferts |
| --- | --- | --- | --- |
| <img src="docs/illustrations/files.png" alt="Liste des fichiers et dossiers" width="200"> | <img src="docs/illustrations/spaces.png" alt="Liste des espaces de projet" width="200"> | <img src="docs/illustrations/share.png" alt="Création d’un dossier dans le sélecteur de destination" width="200"> | <img src="docs/illustrations/transfers.png" alt="Suivi des transferts et de leur progression" width="200"> |

Captures de Arche en anglais réalisées avec un compte et des fichiers fictifs.

Le [site vitrine](https://simon-verbois.github.io/arche/) présente également les lecteurs, le partage Android et le fonctionnement hors ligne dans les sept langues de l’application.

## Développement

Prérequis Android : Flutter 3.47, JDK 17 ou supérieur, SDK Android 36 et un appareil ou un émulateur.

```sh
flutter pub get
flutter devices
flutter run -d <appareil>
```

Dans la session `flutter run`, `r` recharge l’interface et le code Dart à chaud. Utilisez `R` pour redémarrer l’application dans la session. Une modification native Kotlin, du manifeste ou d’une dépendance nécessite une reconstruction.

```sh
flutter analyze
flutter test
flutter build apk --debug
```

Pour publier depuis une branche `main` propre, renseignez la section
`[Unreleased]` de [CHANGELOG.md](CHANGELOG.md), puis lancez
`scripts/release.sh`. Le script attribue le prochain numéro `YYYY.W.ID` de la
semaine ISO, met à jour `VERSION` et pousse ensemble le commit et le tag.
Forgejo exécute les tests, signe l’APK et publie le code et l’APK sur GitHub.

## Connexion

Saisissez l’URL HTTPS de l’instance, puis authentifiez-vous dans le navigateur. Arche récupère l’émetteur, l’identifiant client et les scopes via WebFinger et utilise le flux OIDC avec PKCE. L’instance doit autoriser le retour du client Android OpenCloud sur `oc://android.opencloud.eu`. Un jeton d’application OpenCloud peut aussi être utilisé.

Les images externes contenues dans les documents Markdown sont bloquées par défaut. Elles peuvent être autorisées depuis les paramètres des lecteurs. Sur iOS, un écran de confidentialité masque le contenu dans le sélecteur d’applications.

## Test sur une instance OpenCloud

Le test Android couvre WebDAV, Graph et des parcours d’interface contre une instance de test. Préparez un espace projet et les fichiers `Documents/README.md` et `Notes.txt` dans les fichiers personnels du compte. Préparez un fichier JSON local avec `ARCHE_TEST_SERVER`, `ARCHE_TEST_USER`, `ARCHE_TEST_TOKEN` et `ARCHE_TEST_CA` (certificat PEM encodé en Base64).

```sh
flutter test integration_test/opencloud_test.dart -d <appareil> --dart-define-from-file=/chemin/vers/fixture.json
```

Le certificat de test est chargé uniquement par le test d’intégration. Utilisez un compte et une instance dédiés. Le scénario crée des fichiers temporaires et un lien de partage éphémère.

## Édition et transferts Android

Le menu d’un fichier TXT modifiable donne accès à l’éditeur intégré. Il accepte le texte UTF-8 jusqu’à 4 Mo. Un enregistrement rejoint la file de transferts et conserve la version de départ comme condition côté serveur. En cas de conflit, la modification locale peut être envoyée sous un autre nom depuis l’onglet Transferts.

Android planifie la reprise des transferts et l’actualisation des copies épinglées après la fin du processus, selon la disponibilité du réseau et les contraintes du système. Après un arrêt forcé dans les paramètres Android, il faut rouvrir Arche pour réactiver les tâches. Les téléchargements directs, les transferts et la synchronisation utilisent des canaux de notification distincts, réglables depuis les paramètres de Arche ou d’Android.

Sur Android, chaque espace de Arche apparaît dans le sélecteur de fichiers et dans l’application Fichiers. Un fichier absent du téléphone est téléchargé à l’ouverture, une copie épinglée hors ligne est utilisée sans réseau, et les fichiers déposés ou modifiés par une autre application sont envoyés en arrière-plan. Si le fichier a changé sur le serveur entre-temps, la modification locale est conservée dans une copie « conflict ». Le réglage « Afficher dans l’app Fichiers » permet de masquer ce service, qui l’est aussi lorsque le verrouillage de l’application est actif.

Les partages reçus d’autres applications Android sont limités à 50 fichiers, 2 Gio par fichier et 2 Gio au total. Cette limite ne concerne pas l’import depuis le sélecteur de fichiers.
