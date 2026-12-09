# MIEE Search Latency Regression Report (25-Song Live Benchmark)

Executed via `flutter test test/search_latency_25_songs_benchmark_test.dart --reporter expanded` against live iTunes, Deezer, MusicBrainz, and YouTube providers.

## Aggregate Metrics
- **Songs Tested**: 25 (Tamil, Malayalam, Telugu, Hindi, English, including *Scene* OST tracks)
- **Relevant Match Rate**: **25 / 25 (100%)**
- **First Relevant Song Render Time**:
  - Min: **468 ms** (`aeroplane`)
  - Max: **1220 ms** (`aathiram`)
  - All 25 songs delivered their first verified relevant match in **<= 1220 ms**, even when `YoutubeExplode` timed out at `6000 ms` or MusicBrainz returned HTTP `503`.

## Per-Song Results

| Query | Category | First Song (ms) | Total Search (ms) | Results | Top Result Kind | Top Matched Song | Artist | Provider |
| --- | --- | ---: | ---: | ---: | --- | --- | --- | --- |
| `aathiram` | Malayalam/Tamil OST (Scene) | 1220 | 1949 | 2 | song | Aathiram | Sushin Shyam, The Indian Choral Ensemble & Vaasi | itunes |
| `aeroplane` | Malayalam/Tamil OST (Scene) | 468 | 1452 | 4 | song | Aeroplane | Sushin Shyam, Gana Bala & Rajpriyan | itunes |
| `killin' 'em` | Malayalam/Tamil OST (Scene) | 669 | 1557 | 5 | song | Killin' 'Em | Sushin Shyam, Yung Raja, S.P. Abhishek & Rakendu Mouli | itunes |
| `munbe vaa` | Tamil | 576 | 1529 | 6 | song | Munbe Vaa | A.R. Rahman, Shreya Ghoshal & Naresh Iyer | itunes |
| `vaseegara` | Tamil | 1037 | 1524 | 2 | song | Vaseegara | Harris Jayaraj, Bombay Jayashree & Thamarai | itunes |
| `rowdy baby` | Tamil | 776 | 6026 | 6 | song | Rowdy Baby | Dhanush & Dhee | itunes |
| `why this kolaveri di` | Tamil | 946 | 2601 | 3 | song | Why This Kolaveri Di ? (The Soup of Love) | Anirudh Ravichander & Dhanush | itunes |
| `paathi nee paathi naa` | Tamil | 616 | 1553 | 8 | song | Paathi Nee Paathi Naan (From "Nitham Oru Vaanam") | krithika Nelson & Gopi Sundar | itunes |
| `katchi sera` | Tamil | 707 | 1439 | 7 | song | Katchi Sera (From "Think Indie") | Sai Abhyankkar | itunes |
| `aasa kooda` | Tamil | 515 | 1507 | 4 | song | Aasa Kooda (From "Think Indie") | Sai Abhyankkar & Sai Smriti | itunes |
| `hukum` | Tamil | 561 | 6024 | 8 | song | Hukum | Anirudh Ravichander, Dinker Kalvala & Bhaskarabhatla Ravi Kumar | itunes |
| `arabic kuthu` | Tamil | 1011 | 6039 | 8 | song | Arabic Kuthu (From "Beast") | Anirudh Ravichander & Jonita Gandhi | itunes |
| `pavizha mazha` | Malayalam | 1002 | 6025 | 8 | song | Pavizha Mazha | Venkataraman & Aravindhan | itunes |
| `illuminati` | Malayalam | 964 | 6019 | 2 | song | Illuminati | Dabzee | itunes |
| `jimmiki kammal` | Malayalam | 806 | 6035 | 7 | song | Jimmiki Kammal | Thiruvallur Gana Akash | itunes |
| `naatu naatu` | Telugu | 856 | 1185 | 4 | song | Naatu Naatu | Rahul Sipligunj | itunes |
| `butta bomma` | Telugu | 638 | 1473 | 8 | song | Buttabomma | Armaan Malik | itunes |
| `oo antava` | Telugu | 584 | 798 | 7 | song | Oo Antava Oo Oo Antava [From "Pushpa - The Rise (Part - 01)"] | Indravathi Chauhan & Devi Sri Prasad | itunes |
| `srivalli` | Telugu | 715 | 1316 | 4 | song | Srivalli | Sid Sriram | itunes |
| `tum hi ho` | Hindi | 529 | 6015 | 2 | song | Tum Hi Ho | Mithoon & Arijit Singh | itunes |
| `kesariya` | Hindi | 1119 | 6036 | 3 | song | Kesariya | Pritam, Arijit Singh & Amitabh Bhattacharya | itunes |
| `chaleya` | Hindi | 942 | 6036 | 4 | song | Chaleya | Anirudh Ravichander, Arijit Singh, Shilpa Rao & Kumaar | itunes |
| `brooklyn baby` | English | 862 | 1532 | 1 | song | Brooklyn Baby | Lana Del Rey | itunes |
| `blinding lights` | English | 661 | 1531 | 2 | song | Blinding Lights | The Weeknd | itunes |
| `all the stars` | English | 677 | 1676 | 8 | song | All The Stars | Kendrick Lamar, SZA | itunes |
